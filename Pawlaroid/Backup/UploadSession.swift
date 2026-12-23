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
    private var lastStart: Task<Void, any Error>?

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

    /// Hands iOS every file whose turn it is.
    func start() async throws {
        let start = Task { [lastStart] in
            _ = await lastStart?.result
            try await handOver()
        }
        lastStart = start
        try await start.value
    }

    private func handOver() async throws {
        guard let account = try sessionStore.read() else { return }
        for upload in try await store.nextUploads(limit: .max) {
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
            task.resume()
        }
    }

    private func handle(_ event: UploadDelegate.Event) async {
        switch event {
        case .sent(let task, let bytes):
            if let upload = try? await upload(for: task) { await sent(upload, bytes) }
        case .finished(let task, let body):
            guard let upload = try? await upload(for: task) else { return }
            let response = task.response?.url == task.originalRequest?.url ? task.response as? HTTPURLResponse : nil
            await finished(FinishedUpload(upload: upload, status: response?.statusCode, body: body))
        }
    }

    /// A replaced database starts its IDs over, so the ID alone could be another photo's.
    private func upload(for task: URLSessionTask) async throws -> Upload? {
        guard let id = task.taskDescription.flatMap(Int.init), let upload = try await store.upload(id),
              let path = Self.path(for: upload.file), task.originalRequest?.url?.path().hasSuffix(path) == true
        else { return nil }
        return upload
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
        case finished(URLSessionTask, body: Data)
    }

    let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let bodies = Mutex<[Int: Data]>([:])

    override init() {
        (events, continuation) = AsyncStream.makeStream()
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
        continuation.yield(.finished(task, body: body))
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        continuation.finish()
    }
}
