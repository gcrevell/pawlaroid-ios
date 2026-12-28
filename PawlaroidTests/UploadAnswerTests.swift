import Foundation
import Testing
@testable import Pawlaroid

final class UploadAnswerTests {
    private let folder = URL.temporaryDirectory.appending(path: "UploadAnswerTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let now = Date(timeIntervalSince1970: 1_796_600_400)
    private let store: BackupStore
    private let asset = StoredAsset(id: 7, cloudId: "cloud:a", localId: "a", modifiedAt: nil, files: [.init(type: "photo", sha256: "photo")])

    init() throws {
        store = try BackupStore(folder: folder)
        try FileManager.default.createDirectory(at: store.exports, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("Each status and code has its answer, and an unknown code goes by its status", arguments: [
        (200, nil, .stored), (201, nil, .stored),
        (401, nil, .signedOut),
        (404, "asset_not_found", .prepareAgain), (404, "file_not_declared", .prepareAgain), (404, "new", .prepareAgain),
        (400, "size_mismatch", .prepareAgain), (413, "body_too_long", .prepareAgain), (422, "checksum_mismatch", .prepareAgain),
        (422, "new", .prepareAgain), (413, nil, .prepareAgain),
        (507, "not_enough_space", .outOfSpace), (507, "disk_full", .outOfSpace), (507, "new", .outOfSpace),
        (500, nil, .tryAgain), (503, "new", .tryAgain), (408, nil, .tryAgain), (429, nil, .tryAgain), (404, nil, .tryAgain), (nil, nil, .tryAgain),
        (403, "device_token_required", .failed), (411, "length_required", .failed),
    ] as [(Int?, String?, UploadAnswer)])
    func answers(status: Int?, code: String?, expected: UploadAnswer) async throws {
        #expect(UploadAnswer(finished(try await uploading(), status, code)) == expected)
    }

    @Test("A stored file goes in the index beside the photo's others, and its export is deleted")
    func stored() async throws {
        let upload = try await uploading()

        #expect(try await handle(upload, 201) == .stored)

        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .uploaded])
        #expect(try await store.assets(cloudIds: ["cloud:a"], localIds: []).first?.files.map(\.type) == ["photo", "pairedVideo"])
        #expect(!isExported(upload))
        #expect(try await handle(upload, 200) == .stored)
        #expect(try await store.assets(cloudIds: ["cloud:a"], localIds: []).first?.files.count == 2)
    }

    @Test("Signed out or out of space, the file waits its turn with its export", arguments: [401, 507])
    func stops(status: Int) async throws {
        let upload = try await uploading()

        _ = try await handle(upload, status)

        #expect(try await store.nextUploads(limit: 1, at: now).map(\.id) == [upload.id])
        #expect(isExported(upload))
    }

    @Test("Without an answer, the file waits 1, then 5, then every 30 minutes")
    func waits() async throws {
        var upload = try await uploading()
        for minutes in [1.0, 5, 30, 30] {
            #expect(try await handle(upload, nil) == .tryAgain)
            #expect(try await store.nextTryAt() == now + minutes * 60)
            upload = try await uploading(upload)
        }
        #expect(isExported(upload))
    }

    @Test("Being stopped before it's sent doesn't make a file's first wait longer")
    func stoppedBeforeWaiting() async throws {
        let upload = try await uploading()
        try await store.requeue([upload.id])

        #expect(try await handle(uploading(upload), 503) == .tryAgain)

        #expect(try await store.nextTryAt() == now + 60)
    }

    @Test("A page that comes with a 200 doesn't count as stored")
    func signInPage() {
        let upload = Upload(id: 1, localId: "a", file: file(), state: .uploading, tries: 0)
        #expect(UploadAnswer(FinishedUpload(upload: upload, status: 200, body: Data("<html>".utf8))) == .tryAgain)
    }

    @Test("A photo is prepared again once, even after a relaunch, and then fails until all of it is uploaded")
    func once() async throws {
        let first = try await uploading()
        #expect(try await handle(first, 422) == .prepareAgain)
        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .failed])
        #expect(!isExported(first))

        let second = try await uploading()
        let reopened = try BackupStore(folder: folder)
        #expect(try await handle(second, 404, "asset_not_found", in: reopened) == .failed)
        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .failed])
        #expect(!isExported(second))

        #expect(try await handle(uploading(), 201) == .stored)
        #expect(try await handle(uploading(), 422) == .prepareAgain)
    }

    @Test("One stored file doesn't let the photo's refused one start over")
    func storedBesideRefused() async throws {
        _ = try await store.add([file("photo")], for: "a")
        let photo = try #require(try await store.nextUploads(limit: 1, at: now).first)
        #expect(try await handle(uploading(), 422) == .prepareAgain)
        #expect(try await handle(photo, 201) == .stored)

        #expect(try await handle(uploading(), 422) == .failed)
    }

    @Test("A photo that has nothing left to upload can be prepared again later", arguments: [true, false])
    func nothingLeft(isDescribed: Bool) async throws {
        #expect(try await handle(uploading(), 422) == .prepareAgain)
        _ = try await store.add([], for: "a", indexing: isDescribed ? asset : nil)

        #expect(try await handle(uploading(), 422) == .prepareAgain)
    }

    @Test("An answer nobody expects marks the photo failed")
    func unexpected() async throws {
        let upload = try await uploading()
        #expect(try await handle(upload, 403) == .failed)
        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .failed])
        #expect(!isExported(upload))
    }

    private func handle(_ upload: Upload, _ status: Int?, _ code: String? = nil, in store: BackupStore? = nil) async throws -> UploadAnswer {
        let answers = UploadAnswers(store: store ?? self.store, exporter: AssetExporter(folder: self.store.exports), now: { [now] in now })
        return try await answers.handle(finished(upload, status, code))
    }

    private func finished(_ upload: Upload, _ status: Int?, _ code: String?) -> FinishedUpload {
        FinishedUpload(
            upload: upload, status: status, body: Data((code.map { #"{"error":"No.","code":"\#($0)"}"# } ?? (status == 404 ? "Not found" : "")).utf8))
    }

    /// The video of a photo whose picture is stored already, as iOS uploads it.
    private func uploading(_ waiting: Upload? = nil) async throws -> Upload {
        if waiting == nil {
            let file = file()
            try Data("video".utf8).write(to: store.exports.appending(path: file.export))
            _ = try await store.add([file], for: "a", indexing: asset)
        }
        let upload = try #require(try await store.nextUploads(limit: 2, at: now + 3600).first { $0.file.type == "pairedVideo" })
        try await store.move(upload.id, to: .uploading)
        return try #require(try await store.upload(upload.id))
    }

    private func file(_ type: String = "pairedVideo") -> Upload.File {
        Upload.File(takenAt: now, assetId: 7, type: type, sha256: type, size: 5, export: UUID().uuidString)
    }

    private func isExported(_ upload: Upload) -> Bool {
        FileManager.default.fileExists(atPath: store.exports.appending(path: upload.file.export).path(percentEncoded: false))
    }
}
