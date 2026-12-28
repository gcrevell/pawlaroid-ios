import Foundation
import Testing
@testable import Pawlaroid

final class UploadQueueTests {
    let folder = URL.temporaryDirectory.appending(path: "UploadQueueTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    let now = Date(timeIntervalSince1970: 1_796_600_400)

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("Files come out newest photo first, with a photo's files together and undated photos last")
    func order() async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file(takenAt: nil)], for: "undated")
        _ = try await store.add([file(takenAt: now - 60)], for: "old")
        _ = try await store.add([file()], for: "a")
        _ = try await store.add([file()], for: "b")
        _ = try await store.add([file("pairedVideo")], for: "a")
        _ = try await store.add([file(takenAt: now + 60)], for: "new")

        let uploads = try await store.nextUploads(limit: 10, at: now)

        #expect(uploads.map(\.localId) == ["new", "a", "a", "b", "old", "undated"])
        #expect(uploads.map(\.file.type) == ["photo", "photo", "pairedVideo", "photo", "photo", "photo"])
        #expect(try await store.nextUploads(limit: 2, at: now) == Array(uploads.prefix(2)))
    }

    @Test("A file that's waiting for its next try is passed over until then")
    func nextTry() async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file()], for: "new")
        _ = try await store.add([file(takenAt: now - 60)], for: "old")
        let new = try #require(try await store.nextUploads(limit: 1, at: now).first)

        try await store.move(new.id, to: .uploading)
        try await store.move(new.id, to: .queued, nextTryAt: now + 60)

        #expect(try await store.nextUploads(limit: 10, at: now + 59).map(\.localId) == ["old"])
        #expect(try await store.nextUploads(limit: 10, at: now + 60).map(\.localId) == ["new", "old"])
    }

    @Test("Every state, and each file's tries and waits, are still there after closing and opening")
    func keptAfterReopening() async throws {
        let states: [String: Upload.State] = ["1": .uploaded, "2": .queued, "3": .uploading, "4": .failed]
        let file = file(takenAt: now + 0.123)
        do {
            let store = try BackupStore(folder: folder)
            for localId in states.keys { _ = try await store.add([file], for: localId) }
            for upload in try await store.nextUploads(limit: 10, at: now) {
                try await store.move(upload.id, to: .uploading)
                try await store.move(upload.id, to: .uploading)
                try await store.move(upload.id, to: .queued, nextTryAt: now)
                try await store.move(upload.id, to: .uploading)
                let state = try #require(states[upload.localId])
                try await store.move(upload.id, to: state, nextTryAt: state == .queued ? now + 60 : nil)
            }
        }

        let store = try BackupStore(folder: folder)

        #expect(try await store.uploadStates(localIds: ["1", "2", "3", "4", "unknown"]) == states)
        #expect(try await store.nextUploads(limit: 10, at: now + 59) == [])
        let upload = try #require(try await store.nextUploads(limit: 10, at: now + 60).first)
        #expect(upload == Upload(id: upload.id, localId: "2", file: file, state: .queued, tries: 2, waits: 2))
    }

    @Test("Adding a file that's waiting or uploading again keeps the first and gives back the new export", arguments: [Upload.State.queued, .uploading])
    func addedTwice(state: Upload.State) async throws {
        let store = try BackupStore(folder: folder)
        #expect(try await store.add([file(export: "first")], for: "a") == [])
        let upload = try #require(try await store.nextUploads(limit: 1, at: now).first)
        try await store.move(upload.id, to: state)

        #expect(try await store.add([file(export: "first"), file(export: "second")], for: "a") == ["second"])

        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": state])
        try await store.move(upload.id, to: .queued)
        #expect(try await store.nextUploads(limit: 10, at: now).map(\.file.export) == ["first"])
    }

    @Test("A file that's waiting or uploading is queued for its photo's new asset on the server, but not for none", arguments: [Upload.State.queued, .uploading])
    func newAssetId(state: Upload.State) async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file(assetId: 7, export: "first")], for: "a")
        let upload = try #require(try await store.nextUploads(limit: 1, at: now).first)
        try await store.move(upload.id, to: state, nextTryAt: now + 60)

        #expect(try await store.add([file(assetId: 9, export: "second")], for: "a") == ["second"])
        #expect(try await store.add([file(assetId: nil, export: "third")], for: "a", as: .failed) == ["third"])

        #expect(try await store.nextUploads(limit: 10, at: now).map(\.file) == [file(assetId: 9, export: "first")])
    }

    @Test("Adding a photo again replaces its failed and uploaded files, and a late answer about one changes nothing")
    func addedAfterFinishing() async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file(assetId: nil, export: "still"), file("fullSizePhoto", export: "edit")], for: "a", as: .failed)
        #expect(try await store.add([file(export: "again")], for: "a") == ["still", "edit"])
        let again = try #require(try await store.nextUploads(limit: 1, at: now).first)
        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .queued])

        try await store.move(again.id, to: .uploaded)
        #expect(try await store.add([file(export: "once more")], for: "a") == ["again"])
        try await store.move(again.id, to: .failed)

        let uploads = try await store.nextUploads(limit: 10, at: now)
        #expect(uploads.map(\.file.export) == ["once more"])
        #expect(uploads.map(\.tries) == [0])
    }

    @Test("Adding no files clears only that photo's failed and uploaded ones")
    func addedNothing() async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file(export: "waiting")], for: "a")
        _ = try await store.add([file("pairedVideo", export: "failed")], for: "a", as: .failed)
        _ = try await store.add([file()], for: "b", as: .failed)
        _ = try await store.add([file()], for: "c", as: .failed)

        #expect(try await store.add([], for: "a") == ["failed"])
        #expect(try await store.add([], for: "b") == ["export"])

        #expect(try await store.uploadStates(localIds: ["a", "b", "c"]) == ["a": .queued, "c": .failed])
    }

    @Test("Only files that are still uploading go back in the queue")
    func requeued() async throws {
        let store = try BackupStore(folder: folder)
        var ids: Set<Int> = []
        for state in [Upload.State.uploading, .failed, .uploaded] {
            _ = try await store.add([file()], for: "\(state)")
            let upload = try #require(try await store.nextUploads(limit: 1, at: now).first)
            try await store.move(upload.id, to: state)
            ids.insert(upload.id)
        }

        try await store.requeue(ids)

        #expect(try await store.uploadStates(localIds: ["uploading", "failed", "uploaded"]) == ["uploading": .queued, "failed": .failed, "uploaded": .uploaded])
    }

    @Test("An uploaded file stays uploaded, whatever comes late", arguments: [Upload.State.queued, .uploading, .failed])
    func movedAfterUploading(late: Upload.State) async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file()], for: "a")
        let upload = try #require(try await store.nextUploads(limit: 1, at: now).first)
        try await store.move(upload.id, to: .uploaded)

        try await store.move(upload.id, to: late)

        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .uploaded])
        #expect(try await store.nextUploads(limit: 1, at: now) == [])
    }

    @Test("A photo counts as uploaded only when all of its files are")
    func photoStates() async throws {
        let store = try BackupStore(folder: folder)
        _ = try await store.add([file(), file("pairedVideo")], for: "live")
        let uploads = try await store.nextUploads(limit: 10, at: now)

        try await store.move(uploads[0].id, to: .uploaded)
        #expect(try await store.uploadStates(localIds: ["live"]) == ["live": .queued])
        try await store.move(uploads[1].id, to: .uploading)
        #expect(try await store.uploadStates(localIds: ["live"]) == ["live": .uploading])
        try await store.move(uploads[1].id, to: .failed)
        #expect(try await store.uploadStates(localIds: ["live"]) == ["live": .failed])
        try await store.move(uploads[1].id, to: .uploaded)
        #expect(try await store.uploadStates(localIds: ["live"]) == ["live": .uploaded])
    }

    @Test("The totals count each photo once, by its own state")
    func totals() async throws {
        let store = try BackupStore(folder: folder)
        #expect(try await store.uploadTotals() == [:])
        _ = try await store.add([file(), file("pairedVideo")], for: "live")
        _ = try await store.add([file()], for: "still")
        _ = try await store.add([file()], for: "large", as: .failed)
        let live = try await store.nextUploads(limit: 10, at: now).filter { $0.localId == "live" }

        try await store.move(live[0].id, to: .uploaded)
        #expect(try await store.uploadTotals() == [.queued: 2, .failed: 1])

        try await store.move(live[1].id, to: .uploaded)
        #expect(try await store.uploadTotals() == [.uploaded: 1, .queued: 1, .failed: 1])
    }

    @Test("Everyone watching hears about a change once, and not about one that changes nothing", .timeLimit(.minutes(1)))
    func watching() async throws {
        let store = try BackupStore(folder: folder)
        var first = await store.changes().makeAsyncIterator()
        var second = await store.changes().makeAsyncIterator()

        _ = try await store.add([file(), file("pairedVideo")], for: "live")
        _ = try await store.add([file()], for: "live")
        _ = try await store.add([file()], for: "failed", as: .failed)
        _ = try await store.add([], for: "failed")
        _ = try await store.add([], for: "failed")
        let live = try #require(try await store.nextUploads(limit: 1, at: now).first)
        try await store.move(live.id, to: .uploading)
        try await store.move(live.id, to: .uploading)
        try await store.move(999, to: .failed)
        _ = try await store.add([file()], for: "last")

        for expected in ["live", "failed", "failed", "live", "last"] {
            #expect(await first.next() == expected)
            #expect(await second.next() == expected)
        }
    }

    @Test("Someone watching hears when the index changes, for one photo or for any", .timeLimit(.minutes(1)))
    func watchingIndex() async throws {
        let store = try BackupStore(folder: folder)
        var changes = await store.changes().makeAsyncIterator()
        let stored = StoredAsset(id: 1, cloudId: "cloud:1", localId: "from another device", modifiedAt: nil, files: [])

        _ = try await store.add([], for: "photo", indexing: stored)
        try await store.update([stored])
        try await store.replaceAll(with: [stored], at: now)
        _ = try await store.add([file()], for: "last")

        for expected in ["photo", nil, nil, "last"] {
            #expect(await changes.next() == .some(expected))
        }
    }

    @Test("Watching ends when the store goes away", .timeLimit(.minutes(1)))
    func watchingEnds() async throws {
        var store: BackupStore? = try BackupStore(folder: folder)
        var changes = try #require(await store?.changes()).makeAsyncIterator()

        store = nil

        #expect(await changes.next() == nil)
    }

    @Test("Replacing a damaged file deletes the exports its queue knew about")
    func damagedFile() async throws {
        let exports = try BackupStore(folder: folder).exports
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        _ = try BackupStore(folder: folder)
        #expect(FileManager.default.fileExists(atPath: exports.path(percentEncoded: false)))
        try Data(repeating: 7, count: 4096).write(to: folder.appending(path: "backup.sqlite"))

        _ = try BackupStore(folder: folder)

        #expect(!FileManager.default.fileExists(atPath: exports.path(percentEncoded: false)))
    }

    private func file(
        _ type: String = "photo", takenAt: Date? = Date(timeIntervalSince1970: 1_796_600_400), assetId: Int? = 7, export: String = "export"
    ) -> Upload.File {
        Upload.File(takenAt: takenAt, assetId: assetId, type: type, sha256: "aa", size: 3_000_000_000, export: export)
    }
}
