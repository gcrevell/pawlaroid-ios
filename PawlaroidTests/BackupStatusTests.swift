import Photos
import Testing
@testable import Pawlaroid

@MainActor @Suite(.timeLimit(.minutes(1)))
struct BackupStatusTests {
    private let phone = try! FakePhone()

    @Test("A mixed library is counted by photo, and again after each change")
    func mixed() async throws {
        let store = phone.store
        let photos = ["stored", "sent", "sending", "waiting", "failed", "new"].map(LibraryPhoto.made) + [screenshot("skipped"), screenshot("skipped, stored")]
        try await store.remember(["stored", "sent", "new"].map(known))
        try await store.update([stored(1, "stored"), stored(2, "sent"), stored(3, "skipped, stored")])
        for (localId, state) in ["sent": .uploaded, "sending": .uploading, "waiting": .queued, "failed": .failed] as [String: Upload.State] {
            _ = try await store.add([file("a"), file("b")], for: localId, as: state)
        }

        try await following(photos, settings: BackupSettings(off: [.screenshots])) { shown in
            try await phone.wait { shown.last != nil }
            #expect(shown.last?.counts == [.uploaded: 3, .uploading: 1, .queued: 2, .failed: 1, .skipped: 1])
            #expect(shown.last?.total == 7)

            _ = try await store.add([file("a")], for: "new", as: .failed)
            try await phone.wait { shown.last?[.failed] == 2 }
            #expect(shown.last?[.queued] == 1)
            _ = try await store.add([], for: "deleted from the library", indexing: stored(4, "deleted"))
            try await store.update([])
            try await store.finishBackup(at: Date(timeIntervalSinceReferenceDate: 60))
            try await phone.wait { shown.last?.finishedAt == Date(timeIntervalSinceReferenceDate: 60) }
            #expect(shown.last?.counts == [.uploaded: 3, .uploading: 1, .queued: 1, .failed: 2, .skipped: 1])
        }
    }

    @Test("Many changes at once are counted a few times")
    func busyQueue() async throws {
        try await following([.made("a")]) { shown in
            for _ in 0..<200 { try await phone.store.update([]) }
            _ = try await phone.store.add([file("a")], for: "a", as: .failed)
            try await phone.wait { shown.last?[.failed] == 1 }
            #expect(shown.all.count < 50)
        }
    }

    @Test("A photo no backup has looked at is queued, unless this phone sent it before, and one that changed since is queued")
    func unknown() async throws {
        phone.library.fileTypes = ["no files": [.audio]]
        try await phone.store.update([stored(1, "sent before reinstalling"), stored(2, "edited")])
        try await phone.store.remember([KnownPhoto(localId: "edited", cloudId: "cloud:edited", modifiedAt: .distantPast, fileTypes: [.photo])])

        #expect(try await counts(["new", "sent before reinstalling", "edited", "no files"].map(LibraryPhoto.made)) == [.queued: 2, .uploaded: 1, .skipped: 1])
    }

    @Test("Until the settings load, photos they could skip are left out, and what's stored counts as uploaded")
    func noSettings() async throws {
        try await phone.store.update([stored(1, "no RAW")])
        try await phone.store.remember([KnownPhoto(localId: "no RAW", cloudId: "cloud:no RAW", modifiedAt: LibraryPhoto.made("").modifiedAt, fileTypes: [.photo, .alternatePhoto])])

        #expect(try await counts([.made("new"), .made("no RAW"), screenshot("screenshot")], settings: nil) == [.queued: 1, .uploaded: 1])
    }

    @Test("When everything is skipped, or there's nothing, it's all backed up", arguments: [["a", "b"], []])
    func nothingToUpload(localIds: [String]) async throws {
        let status = try await status(localIds.map(screenshot), settings: BackupSettings(off: [.screenshots]))
        #expect(status.total == 0)
        #expect(status[.skipped] == localIds.count)
        #expect(status.state(after: nil, isRunning: true) == .backedUp)
    }

    @Test("Each state, and the first one when two are true", arguments: [
        ([.queued: 1], nil, .waiting), ([.uploading: 1, .failed: 1], nil, .backingUp), ([.uploaded: 1, .failed: 1], nil, .backedUp),
        ([.queued: 1], .other, .waiting), ([.queued: 1], .notReachable, .notReachable), ([.uploading: 1], .notReachable, .notReachable),
        ([.uploaded: 1], .notReachable, .backedUp), ([.queued: 1], .outOfSpace, .outOfSpace),
    ] as [([PhotoStatus: Int], Backup.Problem?, BackupStatus.State)])
    func states(counts: [PhotoStatus: Int], problem: Backup.Problem?, expected: BackupStatus.State) {
        #expect(BackupStatus(counts: counts, finishedAt: nil).state(after: problem, isRunning: false) == expected)
        #expect(BackupStatus(counts: counts, finishedAt: nil).state(after: problem, isRunning: true) == (expected == .waiting ? .backingUp : expected))
    }

    @Test("The date is when the last backup finished or a file was stored after it, and signing out forgets it")
    func finishedAt() async throws {
        let session = try #require(try phone.sessionStore.read()), backup = phone.backup()
        phone.settingsFailure = .unreachable
        backup.start(for: session)
        try await phone.wait { !backup.isRunning }
        #expect(try await phone.store.lastBackup() == nil)

        phone.settingsFailure = nil
        backup.start(for: session)
        try await phone.wait { !backup.isRunning }
        #expect(try #require(try await phone.store.lastBackup()).timeIntervalSinceNow > -60)

        _ = try await phone.store.add([file("a")], for: "a")
        let later = Date(timeIntervalSinceReferenceDate: 9_000_000_000)
        try await phone.store.markStored(try #require(try await phone.store.nextUploads(limit: 1).first), at: later)
        #expect(try await phone.store.lastBackup() == later)

        backup.signOut()
        try await phone.wait { try await phone.store.lastBackup() == nil }
    }

    private func status(_ photos: [LibraryPhoto], settings: BackupSettings?) async throws -> BackupStatus {
        try await following(photos, settings: settings) { shown in
            try await phone.wait { shown.last != nil }
            return try #require(shown.last)
        }
    }

    private func counts(_ photos: [LibraryPhoto], settings: BackupSettings? = BackupSettings(off: [])) async throws -> [PhotoStatus: Int] {
        try await status(photos, settings: settings).counts
    }

    private final class Shown {
        var all: [BackupStatus] = []
        var last: BackupStatus? { all.last }
    }

    private func following<Result>(
        _ photos: [LibraryPhoto], settings: BackupSettings? = BackupSettings(off: []), check: (Shown) async throws -> Result
    ) async throws -> Result {
        let shown = Shown()
        let following = Task { await BackupStatus.follow(photos, settings: settings, store: phone.store, library: phone.library) { shown.all.append($0) } }
        defer { following.cancel() }
        return try await check(shown)
    }

    private func screenshot(_ localId: String) -> LibraryPhoto {
        LibraryPhoto(localId: localId, mediaType: .image, mediaSubtypes: .photoScreenshot, takenAt: nil, modifiedAt: nil)
    }

    private func known(_ localId: String) -> KnownPhoto {
        KnownPhoto(localId: localId, cloudId: "cloud:\(localId)", modifiedAt: LibraryPhoto.made(localId).modifiedAt, fileTypes: [.photo])
    }

    private func stored(_ id: Int, _ localId: String) -> StoredAsset {
        StoredAsset(id: id, cloudId: "cloud:\(localId)", localId: localId, modifiedAt: LibraryPhoto.made(localId).modifiedAt, files: [.init(type: "photo", sha256: "aa")])
    }

    private func file(_ sha256: String) -> Upload.File {
        Upload.File(takenAt: nil, assetId: 1, type: "photo", sha256: sha256, size: 1, export: UUID().uuidString)
    }
}
