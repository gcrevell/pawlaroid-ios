import Foundation
import Synchronization
import Testing
@testable import Pawlaroid

@Suite(.timeLimit(.minutes(1)))
final class UploadSessionTests {
    let folder = URL.temporaryDirectory.appending(path: "UploadSessionTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    let store: BackupStore
    private let sessionStore = FakeUploadSessionStore()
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

    @Test("After a relaunch, iOS keeps the tasks that match a row, and the other rows are uploaded again")
    func matching() async throws {
        let stub = StubServer(hanging: true)
        let uploads = uploads(to: stub)
        let kept = try await add("kept", as: .uploading), reused = try await add("reused", as: .uploading)
        _ = try await add("lost", as: .uploading)
        let keptTask = try await runningTask(in: uploads, stub, id: kept.id, sha256: "kept")
        let replaced = try await runningTask(in: uploads, stub, id: reused.id, sha256: "replaced")
        let deleted = try await runningTask(in: uploads, stub, id: 999, sha256: "deleted")

        try await uploads.start()

        try await wait { stub.requests.count == 5 && replaced.isCanceled && deleted.isCanceled }
        #expect(Set(stub.requests.dropFirst(3).map { $0.url?.lastPathComponent }) == ["reused", "lost"])
        #expect(keptTask.state == .running)
    }

    @Test("A task made for an earlier sign-in is replaced by one for this sign-in", arguments: [
        (origin: "http://192.168.1.20:7875", token: "old"), (origin: "http://192.168.1.99:7875", token: "new"),
    ])
    func earlierSignIn(origin: String, token: String) async throws {
        let stub = StubServer(hanging: true)
        let uploads = uploads(to: stub)
        let upload = try await add("a", as: .uploading)
        let old = try await runningTask(in: uploads, stub, id: upload.id, sha256: "a", origin: origin, token: token)

        try await uploads.start()

        try await wait { stub.requests.count == 2 && old.isCanceled }
        #expect(stub.requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer new")
        #expect(stub.requests[1].url?.host == "192.168.1.20")
    }

    @Test("A file that now belongs to a new asset is sent to it, and its old task is canceled")
    func newAsset() async throws {
        let stub = StubServer(hanging: true)
        let uploads = uploads(to: stub)
        try await uploads.start()
        let upload = try await add("a")
        let old = try await runningTask(in: uploads, stub, id: upload.id, assetId: 6, sha256: "a")

        try await uploads.start()

        try await wait { stub.requests.count == 2 && old.isCanceled }
        #expect(stub.requests[1].url?.path() == "/api/v1/assets/7/files/a")
    }

    @Test("Signed out, nothing is sent and every file waits")
    func signedOut() async throws {
        let stub = StubServer(hanging: true)
        let uploads = uploads(to: stub)
        let upload = try await add("a", as: .uploading)
        let task = try await runningTask(in: uploads, stub, id: upload.id, sha256: "a")
        sessionStore.session.withLock { $0 = nil }

        try await uploads.start()

        try await wait { task.isCanceled }
        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .queued])
        #expect(stub.requests.count == 1)
    }

    @Test("Stopping takes back every file, and nothing is sent until it resumes")
    func stopped() async throws {
        let stub = StubServer(hanging: true)
        let uploads = uploads(to: stub)
        _ = try await add("a")
        try await uploads.start()
        try await wait { stub.requests.count == 1 }

        try await uploads.stop()
        _ = try await add("b")
        try await uploads.start()
        try await uploads.startOver()

        try await wait { await uploads.session.allTasks.isEmpty }
        #expect(try await store.uploadStates(localIds: ["a", "b"]) == ["a": .queued, "b": .queued])
        #expect(stub.requests.count == 1)

        try await uploads.resume()
        try await wait { stub.requests.count == 3 }
        #expect(try await store.uploadStates(localIds: ["a", "b"]) == ["a": .uploading, "b": .uploading])
    }

    @Test("Stopping during a start leaves no file with iOS")
    func stoppedDuringStart() async throws {
        let uploads = uploads(to: StubServer(hanging: true))
        for name in ["a", "b", "c"] { _ = try await add(name) }

        async let start: Void = uploads.start()
        async let stop: Void = uploads.stop()
        _ = try await (start, stop)

        try await wait { await uploads.session.allTasks.isEmpty }
        #expect(try await store.uploading() == [])
    }

    @Test("A file that waits for its next try is sent once it's due, without another start")
    func nextTry() async throws {
        let stub = StubServer(status: 201)
        let uploads = uploads(to: stub)
        let later = try await add("later"), due = Date.now + 0.3
        try await store.move(later.id, to: .queued, nextTryAt: due)

        try await uploads.start()

        #expect(await next(1).map(\.upload.localId) == ["later"])
        #expect(Date.now >= due)
    }

    @Test("An answer can stop the uploads, and its own file is left as the answer had it")
    func stoppedByAnswer() async throws {
        let stub = StubServer(status: 507)
        let (stopped, stop) = AsyncStream.makeStream(of: Void.self)
        let session = Mutex<UploadSession?>(nil)
        let uploads = UploadSession(store: store, sessionStore: sessionStore, configuration: stub.configuration) { [store] in
            try? await store.move($0.upload.id, to: .failed)
            try? await session.withLock { $0 }?.stop()
            stop.yield()
        }
        session.withLock { $0 = uploads }
        _ = try await add("a")

        try await uploads.start()
        for await _ in stopped.prefix(1) {}

        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .failed])
        session.withLock { $0 = nil }
    }

    @Test("A late answer reaches only its own photo, and one for an earlier sign-in has the file sent again")
    func lateAnswers() async throws {
        let stub = StubServer(status: 201)
        let uploads = uploads(to: stub)
        try await uploads.start()
        let reused = try await add("reused", as: .uploading), old = try await add("old", as: .uploading)
        for task in [
            task(in: uploads, id: reused.id, sha256: "replaced"), task(in: uploads, id: old.id, sha256: "old", token: "old"),
        ] {
            task.resume()
            try await wait { task.state == .completed }
        }

        #expect(await next(1).map(\.upload.id) == [old.id])
        #expect(stub.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer new", "Bearer old", "Bearer new"])
        #expect(try await store.uploadStates(localIds: ["reused", "old"]) == ["reused": .uploading, "old": .uploaded])
    }

    @Test("Files canceled by swiping the app away are sent again once, even when that's canceled too")
    func swipedAway() async throws {
        let stub = StubServer(failing: .cancelled)
        let uploads = uploads(to: stub)
        try await uploads.start()
        for name in ["first", "second"] {
            let upload = try await add(name, as: .uploading)
            task(in: uploads, id: upload.id, sha256: name).resume()
        }

        let answers = await next(2)

        #expect(Set(answers.map(\.upload.localId)) == ["first", "second"])
        #expect(answers.map(\.status) == [nil, nil])
        #expect(stub.requests.count == 4)
    }

    @Test("Opening the app queues what iOS lost or swiping canceled, and sends nothing until a start")
    func reconnected() async throws {
        let stub = StubServer(failing: .cancelled)
        let uploads = uploads(to: stub)
        let swiped = try await add("swiped", as: .uploading)
        _ = try await add("lost", as: .uploading)
        _ = try await add("queued")
        task(in: uploads, id: swiped.id, sha256: "swiped").resume()

        try await uploads.reconnect()

        try await wait { (try? await store.uploading().isEmpty) == true }
        try await Task.sleep(for: .milliseconds(100))
        #expect(stub.requests.count == 1)
        try await uploads.start()
        #expect(Set(await next(3).map(\.upload.localId)) == ["swiped", "lost", "queued"])
    }

    @Test("A start that fails is tried again at the next ending")
    func failedStart() async throws {
        let uploads = uploads(to: StubServer(failing: .cancelled))
        try await uploads.start()
        let upload = try await add("a", as: .uploading)
        sessionStore.failures.withLock { $0 = 1 }
        task(in: uploads, id: upload.id, sha256: "a").resume()
        try await wait { sessionStore.failures.withLock { $0 } == 0 }

        task(in: uploads, id: 999, sha256: "deleted").resume()

        #expect(await next(1).map(\.upload.localId) == ["a"])
    }

    @Test("The ending of a task that was replaced is ignored")
    func replacedTask() async throws {
        let stub = StubServer(hanging: true)
        let uploads = uploads(to: stub)
        let upload = try await add("a"), other = try await add("other")
        try await uploads.start()
        try await wait { stub.requests.count == 2 }
        let tasks = await uploads.session.allTasks
        let replaced = try await runningTask(in: uploads, stub, id: upload.id, sha256: "a")

        replaced.cancel()
        try await wait { replaced.isCanceled }
        tasks.first { $0.taskDescription == String(other.id) }?.cancel()

        #expect(await next(1).map(\.upload.localId) == ["other"])
        #expect(tasks.first { $0.taskDescription == String(upload.id) }?.state == .running)
        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .uploading])
    }

    @Test("A finished upload that's still waiting to be handled isn't sent again")
    func finishedDuringStart() async throws {
        let stub = StubServer(status: 201)
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let uploads = uploads(to: stub) { for await _ in gate {} }
        for name in ["first", "second"] {
            let upload = try await add(name, as: .uploading)
            let task = task(in: uploads, id: upload.id, sha256: name)
            task.resume()
            try await wait { await !uploads.session.allTasks.contains(task) }
        }

        try await uploads.start()
        open.finish()

        #expect(await next(2).map(\.upload.localId) == ["first", "second"])
        #expect(stub.requests.count == 2)
    }

    @Test("iOS hears it's done only after the finished uploads are handled")
    func wake() async throws {
        let uploads = uploads(to: StubServer(status: 201)) { try? await Task.sleep(for: .milliseconds(100)) }
        _ = try await add("a")
        let (done, tell) = AsyncStream.makeStream(of: Bool.self)
        await uploads.wake { tell.yield(Thread.isMainThread) }

        try await uploads.start()
        try await wait { await uploads.session.allTasks.isEmpty }
        (uploads.session.delegate as? any URLSessionDataDelegate)?.urlSessionDidFinishEvents?(forBackgroundURLSession: uploads.session)

        #expect(await done.first { _ in true } == true)
        #expect(try await store.uploadStates(localIds: ["a"]) == ["a": .uploaded])
    }

    @Test("Each report of bytes sent names its upload, and only a task's first one reads the store")
    func bytesSent() async throws {
        let stub = StubServer(hanging: true)
        let (reports, report) = AsyncStream.makeStream(of: (upload: Upload, bytes: Int).self)
        let uploads = UploadSession(
            store: store, sessionStore: sessionStore, configuration: stub.configuration, sent: { report.yield(($0, $1)) }, finished: { _ in })
        let upload = try await add("a", as: .uploading)
        let task = try await runningTask(in: uploads, stub, id: upload.id, sha256: "a")
        let delegate = try #require(uploads.session.delegate as? any URLSessionTaskDelegate)
        var next = reports.makeAsyncIterator()
        let start = ContinuousClock.now

        for bytes in [10, 20] {
            delegate.urlSession?(uploads.session, task: task, didSendBodyData: 10, totalBytesSent: Int64(bytes), totalBytesExpectedToSend: 30)
            let sent = try #require(await next.next())
            #expect(sent.upload.localId == "a" && sent.upload.state == .uploading && sent.bytes == bytes)
            try await store.move(upload.id, to: .failed)
        }
        let idleTime = await uploads.idleTime
        #expect(idleTime < .now - start)
    }

    private func uploads(to stub: StubServer, handling: @escaping @Sendable () async -> Void = {}) -> UploadSession {
        UploadSession(store: store, sessionStore: sessionStore, configuration: stub.configuration) { [report, store] in
            await handling()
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

    private func runningTask(
        in uploads: UploadSession, _ stub: StubServer, id: Int, assetId: Int = 7, sha256: String,
        origin: String = "http://192.168.1.20:7875", token: String = "new"
    ) async throws -> URLSessionTask {
        let before = stub.requests.count
        let task = task(in: uploads, id: id, assetId: assetId, sha256: sha256, origin: origin, token: token)
        task.resume()
        try await wait { stub.requests.count > before }
        return task
    }

    private func add(_ name: String, as state: Upload.State = .queued) async throws -> Upload {
        try Data(name.utf8).write(to: store.exports.appending(path: name))
        _ = try await store.add([Upload.File(takenAt: .now, assetId: 7, type: "photo", sha256: name, size: name.count, export: name)], for: name)
        let upload = try #require(try await store.nextUploads(limit: .max).first { $0.localId == name })
        try await store.move(upload.id, to: state)
        return upload
    }

    private func task(
        in uploads: UploadSession, id: Int, assetId: Int = 7, sha256: String, origin: String = "http://192.168.1.20:7875", token: String = "new"
    ) -> URLSessionTask {
        var request = URLRequest(url: URL(string: "\(origin)/api/v1/assets/\(assetId)/files/\(sha256)")!)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let task = uploads.session.uploadTask(with: request, from: Data())
        task.taskDescription = String(id)
        return task
    }
}

private extension URLSessionTask {
    var isCanceled: Bool { (error as? URLError)?.code == .cancelled }
}

final class FakeUploadSessionStore: SessionStore {
    let session = Mutex<SavedSession?>(
        SavedSession(origin: "http://192.168.1.20:7875", token: "new", username: "alex", deviceId: 1, deviceName: "iPhone")
    )

    let failures = Mutex(0)

    func read() throws -> SavedSession? {
        try failures.withLock {
            guard $0 == 0 else {
                $0 -= 1
                throw CocoaError(.fileReadNoPermission)
            }
        }
        return session.withLock { $0 }
    }

    func save(_ session: SavedSession) throws {}
    func delete() throws {}
}
