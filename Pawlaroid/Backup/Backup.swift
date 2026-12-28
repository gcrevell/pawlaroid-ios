import Foundation
import Observation

/// Runs one backup at a time, and acts on the uploads' answers.
@MainActor @Observable
final class Backup {
    /// Why the last backup stopped.
    enum Problem {
        case notReachable, outOfSpace, signedOut
    }

    private(set) var isRunning = false
    private(set) var problem: Problem?

    private let store: BackupStore
    private let library: any PhotoLibrary
    private let exporter: any PhotoExporter
    private let makeAPI: (SavedSession) -> (any AssetAPI & SettingsAPI)?
    private let makeUploads: (@escaping @Sendable (FinishedUpload) async -> Void) -> UploadSession
    @ObservationIgnored private(set) lazy var uploads = makeUploads { [weak self] in await self?.finished($0) }

    private var session: SavedSession?
    private var last: Task<Void, Never>?
    private var needsAnotherPass = false
    private var wasStartedAgain = false

    init(
        store: BackupStore, library: any PhotoLibrary, exporter: any PhotoExporter,
        makeAPI: @escaping (SavedSession) -> (any AssetAPI & SettingsAPI)?,
        makeUploads: @escaping (@escaping @Sendable (FinishedUpload) async -> Void) -> UploadSession
    ) {
        (self.store, self.library, self.exporter, self.makeAPI, self.makeUploads) = (store, library, exporter, makeAPI, makeUploads)
    }

    func start(for session: SavedSession) {
        if isRunning {
            // iOS cuts off a request when the app is suspended, and the backup can hear about it only after the app is back.
            wasStartedAgain = true
            return
        }
        guard let api = makeAPI(session) else { return }
        self.session = session
        isRunning = true
        problem = nil
        let pass = BackupPass(library: library, exporter: exporter, api: api, store: store, uploads: uploads)
        last = Task { [last] in
            await last?.value
            repeat {
                (needsAnotherPass, wasStartedAgain) = (false, false)
                let problem = await self.problem(running: pass)
                if Task.isCancelled { return }
                self.problem = problem
            } while needsAnotherPass || (wasStartedAgain && problem == .notReachable)
            isRunning = false
        }
    }

    func stop() { stop(nil) }

    private func stop(_ problem: Problem?) {
        self.problem = problem
        session = nil
        isRunning = false
        last?.cancel()
        last = Task { [last, uploads] in
            try? await uploads.stop()
            await last?.value
        }
    }

    private func problem(running pass: BackupPass) async -> Problem? {
        do {
            try await pass.run()
            return nil
        } catch APIError.unauthorized {
            return .signedOut
        } catch {
            return (error as? APIError)?.isLostServer == true ? .notReachable : nil
        }
    }

    private func finished(_ upload: FinishedUpload) async {
        switch try? await UploadAnswers(store: store, exporter: exporter).handle(upload) {
        case .tryAgain: try? await uploads.start()
        case .prepareAgain:
            needsAnotherPass = true
            if !isRunning, let session { start(for: session) }
        case .outOfSpace: stop(.outOfSpace)
        case .signedOut: stop(.signedOut)
        case .stored, .failed, nil: break
        }
    }
}
