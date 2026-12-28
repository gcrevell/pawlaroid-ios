import Foundation
import Synchronization

struct FinishedUpload: Equatable, Sendable {
    let upload: Upload
    /// Nil when the server never answered, or a redirect led to an answer from somewhere else.
    let status: Int?
    let body: Data
}

/// Has iOS upload the queue's files, which it goes on doing while the app is closed.
actor UploadSession {
    /// iOS wakes the app only once it has no uploads left, so it's given every file at once and told to send three at a time.
    /// Over HTTP/2 they share one connection, and it sends them all together.
    static var background: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.pawlaroid.Pawlaroid.uploads")
        configuration.httpMaximumConnectionsPerHost = 3
        return configuration
    }

    nonisolated let session: URLSession
    private let store: BackupStore
    private let sessionStore: any SessionStore
    private let sent: @Sendable (Upload, Int) async -> Void
    private let finished: @Sendable (FinishedUpload) async -> Void
    private let delegate = UploadDelegate()
    private var lastChange: Task<Void, any Error>?
    private var nextTry: Task<Void, any Error>?
    private var isStopped = false
    private var hasMatched = false
    private var hasStarted = false
    private var account: SavedSession?
    /// The latest task made for each row since the app launched.
    private var newTasks: [Int: Int] = [:]
    private var needsStart = false
    /// By task, so the store is read once for a task and not each time some of it is sent.
    private var sending: [Int: Upload] = [:]
    private var lastMove = ContinuousClock.now

    init(
        store: BackupStore, sessionStore: any SessionStore, configuration: URLSessionConfiguration = UploadSession.background,
        sent: @escaping @Sendable (Upload, Int) async -> Void = { _, _ in },
        finished: @escaping @Sendable (FinishedUpload) async -> Void
    ) {
        self.store = store
        self.sessionStore = sessionStore
        self.sent = sent
        self.finished = finished
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        Task { [weak self, events = delegate.events] in
            for await event in events { await self?.handle(event) }
        }
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    /// Finds out what iOS did with its files while the app was closed, and hands it no more of them.
    func reconnect() async throws {
        try await afterLastChange { _ = try await $0.matchTasks() }
    }

    /// Hands iOS every file whose turn it is, and each of the others when its next try is due.
    func start() async throws {
        try await afterLastChange { try await $0.handOver() }
    }

    /// Takes back the files iOS hasn't sent. Nothing starts again until `resume`.
    func stop() async throws {
        isStopped = true
        nextTry?.cancel()
        try await afterLastChange {
            // Should the write fail, the next start queues what's left without a task.
            $0.hasMatched = false
            try await $0.store.requeue($0.cancelStrayTasks(for: nil))
        }
    }

    /// Throws in a canceled task, so that a backup canceled along with a stop can't undo the stop.
    func resume() async throws {
        try Task.checkCancellation()
        isStopped = false
        try await start()
    }

    /// Hands iOS the files it has again. After a lost connection it waits longer before each try, for minutes or hours.
    func startOver() async throws {
        try await afterLastChange {
            try await $0.store.requeue($0.cancelStrayTasks(for: nil))
            try await $0.handOver()
        }
    }

    /// Sends the files that wait for their next try now.
    func endWaits() async throws {
        try await store.endWaits()
        try await start()
    }

    /// Since iOS last got a file, sent some of one or finished one.
    var idleTime: Duration { .now - lastMove }

    private func afterLastChange(_ change: @escaping @Sendable (isolated UploadSession) async throws -> Void) async throws {
        let task = Task { [lastChange] in
            _ = await lastChange?.result
            try await change(self)
        }
        lastChange = task
        try await task.value
    }

    /// iOS wants `done` called once the uploads it woke the app for have been dealt with.
    @MainActor func wake(done: @escaping () -> Void) {
        delegate.done = done
    }

    /// Returns the account the uploads are for.
    private func matchTasks() async throws -> SavedSession? {
        let account = try sessionStore.read()
        let withoutTask = try await cancelStrayTasks(for: account)
        // After that, a row with no task has most likely just finished, and its answer is on the way.
        if !hasMatched || account != self.account {
            try await store.requeue(withoutTask)
            self.account = account
            hasMatched = true
        }
        return account
    }

    private func handOver() async throws {
        if isStopped { return }
        hasStarted = true
        guard let account = try await matchTasks() else { return }
        for upload in try await store.nextUploads(limit: .max) where !isStopped {
            try await store.move(upload.id, to: .uploading)
            let export = store.exports.appending(path: upload.file.export)
            // Making a task for a missing file crashes, so nothing can come between this check and the task.
            guard let request = Self.request(for: upload.file, account),
                  FileManager.default.isReadableFile(atPath: export.path(percentEncoded: false))
            else {
                try await store.move(upload.id, to: .failed)
                continue
            }
            let task = session.uploadTask(with: request, fromFile: export)
            task.taskDescription = String(upload.id)
            newTasks[upload.id] = task.taskIdentifier
            task.resume()
            lastMove = .now
        }
        nextTry?.cancel()
        guard !isStopped, let date = try await store.nextTryAt() else { return }
        nextTry = Task { [weak self] in
            try await Task.sleep(for: .seconds(date.timeIntervalSinceNow))
            try await self?.start()
        }
    }

    /// Returns the rows that say uploading with no task behind them.
    private func cancelStrayTasks(for account: SavedSession?) async throws -> Set<Int> {
        let tasks = await session.allTasks
        let unhandled = delegate.unhandled.withLock { $0 }
        var withoutTask = Set(try await store.uploading().map(\.id))
        for task in tasks {
            if let upload = try await upload(for: task), isCurrent(task, upload, account), withoutTask.remove(upload.id) != nil { continue }
            task.taskDescription = nil
            task.cancel()
        }
        for task in unhandled {
            if let upload = try await upload(for: task) { withoutTask.remove(upload.id) }
        }
        return withoutTask
    }

    private func handle(_ event: UploadDelegate.Event) async {
        switch event {
        case .sent(let task, let bytes):
            lastMove = .now
            let id = task.taskIdentifier
            if sending[id] == nil { sending[id] = try? await upload(for: task) }
            if let upload = sending[id] { await sent(upload, bytes) }
        case .finished(let task, let body, let error):
            lastMove = .now
            sending[task.taskIdentifier] = nil
            try? await finish(task, body, error)
            let isLast = delegate.unhandled.withLock {
                $0.remove(task)
                return $0.isEmpty
            }
            if needsStart, isLast, (try? await start()) != nil { needsStart = false }
        case .allFinished:
            await delegate.tellIOS()
        }
    }

    private func finish(_ task: URLSessionTask, _ body: Data, _ error: URLError?) async throws {
        guard let upload = try await upload(for: task) else { return }
        // Swiping the app away cancels its tasks, and the next launch hears about it.
        let wasSwipedAway = error?.code == .cancelled && newTasks[upload.id] == nil
        if !wasSwipedAway, isCurrent(task, upload, try sessionStore.read()) {
            let response = task.response?.url == task.originalRequest?.url ? task.response as? HTTPURLResponse : nil
            await finished(FinishedUpload(upload: upload, status: response?.statusCode, body: body))
        } else {
            try await store.move(upload.id, to: .queued)
            needsStart = hasStarted
        }
    }

    /// A replaced database starts its IDs over, so the ID alone could be another photo's.
    private func upload(for task: URLSessionTask) async throws -> Upload? {
        guard let id = task.taskDescription.flatMap(Int.init), let upload = try await store.upload(id),
              let path = Self.path(for: upload.file), task.originalRequest?.url?.path().hasSuffix(path) == true,
              newTasks[id] == nil || newTasks[id] == task.taskIdentifier
        else { return nil }
        return upload
    }

    private func isCurrent(_ task: URLSessionTask, _ upload: Upload, _ account: SavedSession?) -> Bool {
        guard let account, let request = Self.request(for: upload.file, account), let made = task.originalRequest else { return false }
        return made.url == request.url
            && made.value(forHTTPHeaderField: "Authorization") == request.value(forHTTPHeaderField: "Authorization")
    }

    private static func path(for file: Upload.File) -> String? {
        file.assetId.map { "/api/v1/assets/\($0)/files/\(file.sha256)" }
    }

    private static func request(for file: Upload.File, _ account: SavedSession) -> URLRequest? {
        guard let path = path(for: file), let origin = URL(string: account.origin) else { return nil }
        var request = URLRequest(url: origin.appending(path: path))
        request.httpMethod = "PUT"
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        return request
    }
}

private final class UploadDelegate: NSObject, URLSessionDataDelegate {
    enum Event {
        case sent(URLSessionTask, bytes: Int)
        case finished(URLSessionTask, body: Data, error: URLError?)
        case allFinished
    }

    let events: AsyncStream<Event>
    /// The finished tasks that are still in `events`.
    let unhandled = Mutex<Set<URLSessionTask>>([])
    @MainActor var done: (() -> Void)?
    private let continuation: AsyncStream<Event>.Continuation
    private let bodies = Mutex<[Int: Data]>([:])

    override init() {
        (events, continuation) = AsyncStream.makeStream()
    }

    @MainActor func tellIOS() {
        done?()
        done = nil
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
        continuation.yield(.sent(task, bytes: Int(totalBytesSent)))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        bodies.withLock { $0[dataTask.taskIdentifier, default: Data()] += data }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let body = bodies.withLock { $0.removeValue(forKey: task.taskIdentifier) } ?? Data()
        unhandled.withLock { _ = $0.insert(task) }
        continuation.yield(.finished(task, body: body, error: error as? URLError))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        continuation.yield(.allFinished)
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        continuation.finish()
    }
}
