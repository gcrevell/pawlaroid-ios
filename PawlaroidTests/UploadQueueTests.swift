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

    @Test("Every state, and each file's tries, are still there after closing and opening")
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
        #expect(upload == Upload(id: upload.id, localId: "2", file: file, tries: 2))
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
