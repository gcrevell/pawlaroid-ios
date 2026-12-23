import Foundation
import Synchronization
import Testing
@testable import Pawlaroid

@Suite(.timeLimit(.minutes(1)))
final class UploadSessionTests {
    let folder = URL.temporaryDirectory.appending(path: "UploadSessionTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    let store: BackupStore
    private let sessionStore = FakeSessionStore()
    let finished: AsyncStream<FinishedUpload>
    private let report: AsyncStream<FinishedUpload>.Continuation

    init() throws {
        store = try BackupStore(folder: folder)
        try FileManager.default.createDirectory(at: store.exports, withIntermediateDirectories: true)
        (finished, report) = AsyncStream.makeStream()
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("A file is put at its photo and hash with the session's token, and its answer is reported")
    func request() async throws {
        let stub = StubServer(status: 507, body: #"{"code":"disk_full"}"#)
        let uploads = uploads(to: stub)
        let upload = try await add("a")

        try await uploads.start()

        let answer = try #require(await next(1).first)
        #expect(answer.upload.id == upload.id)
        #expect(answer.status == 507)
        #expect(answer.body == stub.answers[0])
        let request = try #require(stub.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "http://192.168.1.20:7875/api/v1/assets/7/files/a")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer new")
        #expect(stub.bodies == [Data("a".utf8)])
        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .uploading])
    }

    @Test("Starting twice at once sends a file once")
    func startedTwice() async throws {
        let stub = StubServer(status: 201)
        let uploads = uploads(to: stub)
        _ = try await add("a")

        async let first: Void = uploads.start()
        async let second: Void = uploads.start()
        _ = try await (first, second)

        #expect(await next(1).map(\.status) == [201])
        #expect(stub.requests.count == 1)
    }

    @Test("An upload the server never answers has no status")
    func noAnswer() async throws {
        let uploads = uploads(to: StubServer(failing: .networkConnectionLost))
        _ = try await add("a")
        try await uploads.start()
        #expect(await next(1).map(\.status) == [nil])
    }

    @Test("An answer from where a redirect led has no status, because the server doesn't have the file")
    func redirected() async throws {
        let stub = StubServer(status: 200, body: "<html>Sign in</html>", redirectingTo: URL(string: "https://wifi.example.com/sign-in"))
        let uploads = uploads(to: stub)
        _ = try await add("a")

        try await uploads.start()

        #expect(await next(1).map(\.status) == [nil])
        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .uploading])
        #expect(stub.requests.count == 1)
    }

    @Test("A file whose export is gone fails, and the others still upload")
    func missingExport() async throws {
        let uploads = uploads(to: StubServer(status: 201))
        let gone = try await add("gone")
        try FileManager.default.removeItem(at: store.exports.appending(path: gone.file.export))
        _ = try await add("a")

        try await uploads.start()

        #expect(await next(1).map(\.upload.localId) == ["a"])
        #expect(try await store.uploadStates(localIds: ["gone"]) == ["gone": .failed])
    }

    @Test("Signed out, nothing is sent and every file waits")
    func signedOut() async throws {
        let stub = StubServer(status: 201)
        let uploads = uploads(to: stub)
        _ = try await add("a")
        sessionStore.session.withLock { $0 = nil }

        try await uploads.start()

        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .queued])
        #expect(stub.requests.isEmpty)
    }

    @Test("A late answer reaches only its own photo", arguments: [(assetId: 7, sha256: "replaced"), (assetId: 6, sha256: "reused")])
    func lateAnswers(assetId: Int, sha256: String) async throws {
        let uploads = uploads(to: StubServer(status: 201))
        let reused = try await add("reused", as: .uploading), last = try await add("last", as: .uploading)
        for task in [
            task(in: uploads, id: reused.id, assetId: assetId, sha256: sha256), task(in: uploads, id: last.id, sha256: "last"),
        ] {
            task.resume()
            try await wait { task.state == .completed }
        }

        #expect(await next(1).map(\.upload.id) == [last.id])
        #expect(try await store.uploadStates(localIds: ["reused"]) == ["reused": .uploading])
    }

    private func uploads(to stub: StubServer) -> UploadSession {
        UploadSession(store: store, sessionStore: sessionStore, configuration: stub.configuration) { [report, store] in
            if $0.status == 201 { try? await store.move($0.upload.id, to: .uploaded) }
            report.yield($0)
        }
    }

    private func next(_ count: Int) async -> [FinishedUpload] {
        var uploads: [FinishedUpload] = []
        for await upload in finished.prefix(count) { uploads.append(upload) }
        return uploads
    }

    private func wait(until isTrue: () async -> Bool) async throws {
        while await !isTrue() { try await Task.sleep(for: .milliseconds(1)) }
    }

    private func add(_ name: String, as state: Upload.State = .queued) async throws -> Upload {
        try Data(name.utf8).write(to: store.exports.appending(path: name))
        _ = try await store.add([Upload.File(takenAt: .now, assetId: 7, type: "photo", sha256: name, size: name.count, export: name)], for: name)
        let upload = try #require(try await store.nextUploads(limit: .max).first { $0.localId == name })
        try await store.move(upload.id, to: state)
        return upload
    }

    private func task(in uploads: UploadSession, id: Int, assetId: Int = 7, sha256: String) -> URLSessionTask {
        var request = URLRequest(url: URL(string: "http://192.168.1.20:7875/api/v1/assets/\(assetId)/files/\(sha256)")!)
        request.httpMethod = "PUT"
        let task = uploads.session.uploadTask(with: request, from: Data())
        task.taskDescription = String(id)
        return task
    }
}

private final class FakeSessionStore: SessionStore {
    let session = Mutex<SavedSession?>(
        SavedSession(origin: "http://192.168.1.20:7875", token: "new", username: "alex", deviceId: 1, deviceName: "iPhone")
    )

    func read() throws -> SavedSession? { session.withLock { $0 } }
    func save(_ session: SavedSession) throws {}
    func delete() throws {}
}
