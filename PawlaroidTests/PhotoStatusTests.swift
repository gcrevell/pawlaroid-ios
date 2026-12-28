import Photos
import Synchronization
import Testing
@testable import Pawlaroid

final class PhotoStatusTests {
    let folder = URL.temporaryDirectory.appending(path: "PhotoStatusTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("Each state gives its badge", arguments: [
        (.queued, .queued), (.uploading, .uploading), (.uploaded, .uploaded), (.failed, .failed), (nil, .queued),
    ] as [(Upload.State?, PhotoStatus)])
    func states(upload: Upload.State?, expected: PhotoStatus) {
        #expect(status(upload: upload) == expected)
    }

    @Test("The queue comes before the index", arguments: [
        (.queued, .queued), (.uploading, .uploading), (.failed, .failed), (.uploaded, .uploaded), (nil, .uploaded),
    ] as [(Upload.State?, PhotoStatus)])
    func queueBeforeIndex(upload: Upload.State?, expected: PhotoStatus) {
        #expect(status(upload: upload, stored: ["photo"]) == expected)
    }

    @Test("A setting skips a photo that isn't stored or waiting, and a stored one stays Uploaded")
    func skipped() {
        let noScreenshots = BackupSettings(off: [.screenshots])
        #expect(status(.photoScreenshot, settings: noScreenshots) == .skipped)
        #expect(status(.photoScreenshot, stored: [], settings: noScreenshots) == .skipped)
        #expect(status(.photoScreenshot, stored: ["photo"], settings: noScreenshots) == .uploaded)
        #expect(status(.photoScreenshot, stored: ["photo"], storedAt: FakePhoto.modified - 1, settings: noScreenshots) == .uploaded)
        #expect(status(.photoScreenshot, stored: ["photo"], isNewest: false, settings: noScreenshots) == .uploaded)
        #expect(status(.photoScreenshot, upload: .queued, settings: noScreenshots) == .queued)
        #expect(status(settings: noScreenshots) == .queued)
    }

    @Test("A Live Photo is Uploaded only once both of its files are, unless the settings leave out its video")
    func livePhoto() {
        let live: Set<PHAssetResourceType> = [.photo, .pairedVideo]
        #expect(status(stored: ["photo"], files: live) == .queued)
        #expect(status(stored: ["pairedVideo"], files: live) == .queued)
        #expect(status(stored: ["photo", "pairedVideo"], files: live) == .uploaded)
        #expect(status(stored: ["photo"], files: live, settings: BackupSettings(off: [.livePhotoVideos])) == .uploaded)
    }

    @Test("A photo changed since it was stored isn't Uploaded, and the server's dates have only milliseconds")
    func changedSince() {
        #expect(status(stored: ["photo"], storedAt: FakePhoto.modified - 0.0004) == .uploaded)
        #expect(status(stored: ["photo"], storedAt: FakePhoto.modified - 1) == .queued)
        #expect(status(stored: ["photo"], storedAt: FakePhoto.modified + 1) == .uploaded)
        #expect(status(stored: ["photo"], storedAt: nil) == .queued)
        #expect(status(upload: .uploaded, stored: ["photo"], storedAt: FakePhoto.modified - 1) == .queued)
    }

    @Test("A photo whose newest edit the server is missing isn't Uploaded, unless this device doesn't have that edit yet", arguments: [
        (false, 0, .queued), (true, 0, .uploaded), (nil, 0, .uploaded), (false, 0.0004, .queued), (false, 60, .uploaded),
    ] as [(Bool?, TimeInterval, PhotoStatus)])
    func missingEdit(isNewest: Bool?, later: TimeInterval, expected: PhotoStatus) {
        #expect(status(stored: ["photo"], isNewest: isNewest, storedAt: FakePhoto.modified + later) == expected)
    }

    @Test("A photo with no files to back up is Skipped, even when the index has it")
    func noFiles() {
        #expect(status(files: [.audio]) == .skipped)
        #expect(status(stored: [], files: []) == .skipped)
    }

    @Test("Before the settings load, a photo has a badge only if no setting could change it")
    func noSettings() {
        #expect(status(upload: .failed, settings: nil) == .failed)
        #expect(status(stored: ["photo", "alternatePhoto"], files: [.photo, .alternatePhoto], settings: nil) == .uploaded)
        #expect(status(stored: ["photo"], files: [.photo, .alternatePhoto], settings: nil) == nil)
        #expect(status(settings: nil) == nil)
    }

    @Test("When a photo's files differ, a failed one shows first, then one uploading, then one waiting")
    func filesDiffer() async throws {
        let store = try BackupStore(folder: folder)
        let states: [String: [Upload.State]] = [
            "failed": [.uploaded, .queued, .failed, .uploading], "uploading": [.uploaded, .uploading, .queued],
            "queued": [.queued, .uploaded], "uploaded": [.uploaded, .uploaded],
        ]
        for (localId, states) in states {
            _ = try await store.add(states.indices.map { file("\($0)") }, for: localId)
        }
        for upload in try await store.nextUploads(limit: 100) {
            let state = try #require(states[upload.localId]?[Int(upload.file.sha256)!])
            try await store.move(upload.id, to: state)
        }

        let statuses = try await lookup(in: store, cloudIds: ["uploaded": nil]).statuses(of: states.keys.map(FakePhoto.init), settings: BackupSettings(off: []))

        #expect(statuses == ["failed": .failed, "uploading": .uploading, "queued": .queued, "uploaded": .uploaded])
    }

    @Test("The index is matched by cloud ID first, then by local ID for an asset with none, and a photo with no answer has no status")
    func matching() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([
            stored(1, cloudId: "cloud:both", localId: "another device's"),
            stored(2, cloudId: nil, localId: "both", files: []),
            stored(3, cloudId: nil, localId: "local"),
            stored(4, cloudId: "cloud:other", localId: "taken"),
        ])
        _ = try await store.add([file("aa")], for: "uploaded, unanswered", as: .uploaded)
        let lookup = lookup(in: store, cloudIds: ["both": "cloud:both", "local": nil, "taken": "cloud:taken"])

        let statuses = try await lookup.statuses(of: ["both", "local", "taken", "unanswered", "uploaded, unanswered"].map(FakePhoto.init), settings: BackupSettings(off: []))

        #expect(statuses == ["both": .uploaded, "local": .uploaded, "taken": .queued])
        #expect(try await lookup.statuses(of: ["taken", "unanswered"].map(FakePhoto.init), settings: nil) == ["taken": nil])
    }

    @Test("PhotoKit isn't asked about a photo that's waiting in the queue")
    func waitingAsksNothing() async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file("aa")], for: "waiting")
        let asked = Mutex<[String]>([])
        let lookup = PhotoStatusLookup(store: store) { ids in
            asked.withLock { $0 += ids }
            return Dictionary(uniqueKeysWithValues: ids.map { ($0, nil) })
        } availableTypes: { photo in
            asked.withLock { $0.append(photo.localIdentifier) }
            return [.photo]
        }

        let statuses = try await lookup.statuses(of: ["waiting", "new"].map(FakePhoto.init), settings: BackupSettings(off: []))

        #expect(statuses == ["waiting": .queued, "new": .queued])
        #expect(asked.withLock { $0 } == ["new", "new"])
    }

    @Test("What's remembered of a photo's files is used until the photo changes", arguments: [(0.0, PhotoStatus.uploaded), (-60, .queued)])
    func rememberedFiles(earlier: TimeInterval, expected: PhotoStatus) async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([stored(1, cloudId: nil, localId: "a")])
        try await store.remember([KnownPhoto(localId: "a", cloudId: nil, modifiedAt: FakePhoto.modified + earlier, fileTypes: [.photo])])
        let lookup = PhotoStatusLookup(store: store, cloudIds: { _ in ["a": nil] }, availableTypes: { _ in [.photo, .adjustmentData] })

        #expect(try await lookup.statuses(of: [FakePhoto("a")], settings: BackupSettings(off: [])) == ["a": expected])
    }

    @Test("The percentage counts all of a photo's bytes, so its larger file moves it more, and rounds down")
    @MainActor func percentOfTwoFiles() async throws {
        let store = try BackupStore(folder: folder)
        let (still, video) = try await uploadLivePhoto(in: store)
        let progress = UploadProgress()
        #expect(try await percent(in: store, progress) == 0)

        progress.record(still, bytes: 100)
        #expect(try await percent(in: store, progress) == 10)
        progress.record(video, bytes: 450)
        #expect(try await percent(in: store, progress) == 55)
        progress.record(video, bytes: 899)
        #expect(try await percent(in: store, progress) == 99)
    }

    @Test("A file that starts over counts from zero, and its photo's other file keeps its bytes")
    @MainActor func percentAfterRetry() async throws {
        let store = try BackupStore(folder: folder)
        let (still, video) = try await uploadLivePhoto(in: store)
        let progress = UploadProgress()
        progress.record(still, bytes: 100)
        progress.record(video, bytes: 450)

        try await store.move(video.id, to: .queued)
        #expect(try await percent(in: store, progress) == 10)
        try await store.move(video.id, to: .uploading)
        #expect(try await percent(in: store, progress) == 10)

        let again = try #require(try await store.upload(video.id))
        progress.record(again, bytes: 90)
        #expect(try await percent(in: store, progress) == 19)
    }

    @Test("A photo that's fully sent says 100% and isn't Uploaded until the server answers for every file")
    @MainActor func percentBeforeAnswer() async throws {
        let store = try BackupStore(folder: folder)
        let (still, video) = try await uploadLivePhoto(in: store)
        let progress = UploadProgress()
        progress.record(still, bytes: 100)
        progress.record(video, bytes: 900)
        #expect(try await percent(in: store, progress) == 100)
        #expect(try await store.uploadStates(localIds: ["live"]) == ["live": .uploading])

        try await store.move(still.id, to: .uploaded)
        progress.forget(still)
        #expect(try await percent(in: store, progress) == 100)
        #expect(try await store.uploadStates(localIds: ["live"]) == ["live": .uploading])

        try await store.move(video.id, to: .uploaded)
        #expect(try await store.uploadStates(localIds: ["live"]) == ["live": .uploaded])
    }

    @Test("A file that's already uploaded counts in full")
    @MainActor func percentWithStoredFile() async throws {
        let store = try BackupStore(folder: folder)
        let (still, video) = try await uploadLivePhoto(in: store)
        try await store.move(still.id, to: .uploaded)
        let progress = UploadProgress()
        #expect(try await percent(in: store, progress) == 10)
        progress.record(video, bytes: 450)
        #expect(try await percent(in: store, progress) == 55)
    }

    /// The still is 100 bytes and the video 900.
    @MainActor private func uploadLivePhoto(in store: BackupStore) async throws -> (still: Upload, video: Upload) {
        _ = try await store.add([file("still", size: 100), file("video", size: 900)], for: "live")
        for upload in try await store.nextUploads(limit: 2) { try await store.move(upload.id, to: .uploading) }
        let uploads = try await store.uploading()
        return (try #require(uploads.first { $0.file.size == 100 }), try #require(uploads.first { $0.file.size == 900 }))
    }

    @MainActor private func percent(in store: BackupStore, _ progress: UploadProgress) async throws -> Int {
        progress.percent(of: try #require(try await store.uploads(localIds: ["live"])["live"]))
    }

    @Test("In the timeline, a photo is uploaded once the server has a file of it and the queue has none left")
    func timeline() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([
            stored(1, cloudId: "cloud:here", localId: "here"),
            stored(2, cloudId: "cloud:moved", localId: "another device's"),
            stored(3, cloudId: nil, localId: "empty", files: []),
            stored(4, cloudId: nil, localId: "half"),
        ])
        _ = try await store.add([file("aa")], for: "half")
        _ = try await store.add([file("aa")], for: "done", as: .uploaded)
        _ = try await store.add([file("aa")], for: "failed", as: .failed)
        let localIds = ["here", "moved", "empty", "half", "done", "failed", "new"]

        let first = try await uploadedMonths(localIds, in: store)
        #expect(first.uploaded == [1, 0, 0, 0, 1, 0, 0])
        #expect(first.unknown == ["moved", "empty", "new"])

        let second = try await uploadedMonths(localIds, in: store, knownCloudIds: ["moved": "cloud:moved", "empty": nil, "new": "cloud:new"])
        #expect(second.uploaded == [1, 1, 0, 0, 1, 0, 0])
        #expect(second.unknown.isEmpty)
    }

    @Test("The timeline doesn't ask for cloud IDs, which is slow, when every photo on the server is found by its local ID")
    func timelineCloudIds() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([stored(1, cloudId: "cloud:here", localId: "here"), stored(2, cloudId: nil, localId: "deleted")])

        #expect(try await uploadedMonths(["here", "new"], in: store) == ([1, 0], []))
    }

    @Test("In the timeline, a photo the settings skip has no bar unless it's uploaded or in the queue")
    func skippedInTimeline() async throws {
        let store = try BackupStore(folder: folder)
        try await store.update([stored(1, cloudId: nil, localId: "stored")])
        _ = try await store.add([file("aa")], for: "queued")
        let settings = BackupSettings(off: [.screenshots])

        #expect(try await uploadedMonths(["stored", "queued", "skipped"], in: store, settings: settings).uploaded == [1, 0])
        #expect(try await uploadedMonths(["stored", "queued", "skipped"], in: store, settings: nil).uploaded == [1, 0, 0])
    }

    /// Each photo is a screenshot from a month of its own.
    private func uploadedMonths(
        _ localIds: [String], in store: BackupStore, settings: BackupSettings? = BackupSettings(off: []), knownCloudIds: [String: String?] = [:]
    ) async throws -> (uploaded: [Double], unknown: [String]) {
        let photos = localIds.enumerated().map { index, localId in
            LibraryPhoto(
                localId: localId, mediaType: .image, mediaSubtypes: .photoScreenshot,
                takenAt: FakePhoto.modified - Double(index) * 40 * 86_400, modifiedAt: nil)
        }
        let (timeline, unknown) = try await lookup(in: store).timeline(of: photos, settings: settings, knownCloudIds: knownCloudIds)
        return (timeline.months.map(\.uploaded), unknown)
    }

    private func status(
        _ subtypes: PHAssetMediaSubtype = [], upload: Upload.State? = nil, stored types: [String]? = nil, isNewest: Bool? = nil,
        storedAt: Date? = FakePhoto.modified,
        files: Set<PHAssetResourceType> = [.photo], settings: BackupSettings? = BackupSettings(off: [])
    ) -> PhotoStatus? {
        let photo = LibraryPhoto(localId: "photo", mediaType: .image, mediaSubtypes: subtypes, takenAt: nil, modifiedAt: FakePhoto.modified)
        let stored = types.map { stored(1, cloudId: nil, localId: "photo", files: $0, isNewest: isNewest, modifiedAt: storedAt) }
        return PhotoStatus(of: photo, upload: upload, stored: stored, settings: settings, availableTypes: files)
    }

    private func stored(
        _ id: Int, cloudId: String?, localId: String, files: [String] = ["photo"], isNewest: Bool? = nil, modifiedAt: Date? = FakePhoto.modified
    ) -> StoredAsset {
        StoredAsset(
            id: id, cloudId: cloudId, localId: localId, modifiedAt: modifiedAt,
            files: files.map { .init(type: $0, sha256: "aa", isNewest: isNewest) })
    }

    private func file(_ sha256: String, size: Int = 1) -> Upload.File {
        Upload.File(takenAt: nil, assetId: 7, type: "photo", sha256: sha256, size: size, export: sha256)
    }

    private func lookup(in store: BackupStore, cloudIds: [String: String?] = [:]) -> PhotoStatusLookup {
        PhotoStatusLookup(store: store, cloudIds: { ids in cloudIds.filter { ids.contains($0.key) } }, availableTypes: { _ in [.photo] })
    }
}

final class FakePhoto: PHAsset, @unchecked Sendable {
    static let modified = Date(timeIntervalSince1970: 1_796_600_400.1234)

    private let localId: String

    init(_ localId: String) { self.localId = localId }

    override var localIdentifier: String { localId }
    override var mediaType: PHAssetMediaType { .image }
    override var mediaSubtypes: PHAssetMediaSubtype { [] }
    override var creationDate: Date? { nil }
    override var modificationDate: Date? { Self.modified }
}
