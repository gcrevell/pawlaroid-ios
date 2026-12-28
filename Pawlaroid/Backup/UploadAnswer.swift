import Foundation

/// What the server's answer to an upload means for the backup.
enum UploadAnswer: Equatable, Sendable {
    case stored, signedOut, outOfSpace, tryAgain
    /// The photo has to be exported and described again, because the server didn't expect this file or got another one.
    case prepareAgain
    case failed

    init(_ finished: FinishedUpload) {
        struct Body: Decodable { let code: String? }
        let hasCode = (try? JSONDecoder().decode(Body.self, from: finished.body))?.code != nil
        self = switch finished.status {
        // The server sends no body with these. One that has a body is most likely a Wi-Fi network's sign-in page.
        case 200, 201: finished.body.isEmpty ? .stored : .tryAgain
        case 401: .signedOut
        // The server names each of its own 404s. One without a code is from a proxy that can't find the server.
        case 404 where !hasCode: .tryAgain
        case 400, 404, 413, 422: .prepareAgain
        case 507: .outOfSpace
        case nil, 408, 429, (500...)?: .tryAgain
        default: .failed
        }
    }
}

struct UploadAnswers: Sendable {
    let store: BackupStore
    let exporter: any PhotoExporter
    var now: @Sendable () -> Date = { .now }

    /// Moves the file along in the queue. The caller stops the queue for `signedOut` and `outOfSpace`,
    /// starts it for `tryAgain`, and runs another backup for `prepareAgain`.
    func handle(_ finished: FinishedUpload) async throws -> UploadAnswer {
        let upload = finished.upload
        var answer = UploadAnswer(finished)
        switch answer {
        case .stored: try await store.markStored(upload)
        case .signedOut, .outOfSpace: try await store.move(upload.id, to: .queued)
        case .tryAgain:
            let minutes = upload.waits == 0 ? 1.0 : upload.waits == 1 ? 5 : 30
            try await store.move(upload.id, to: .queued, nextTryAt: now() + minutes * 60)
        case .prepareAgain: if try await !store.refuse(upload) { answer = .failed }
        case .failed: try await store.move(upload.id, to: .failed)
        }
        if [.stored, .prepareAgain, .failed].contains(answer) { exporter.delete([upload.file.export]) }
        return answer
    }
}
