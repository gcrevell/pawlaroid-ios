import BackgroundTasks
import Foundation
import Observation

/// Runs one backup at a time, and acts on the uploads' answers.
@MainActor @Observable
final class Backup {
    /// Why the last backup stopped.
    enum Problem {
        case notReachable, outOfSpace, signedOut, other
    }

    private(set) var isRunning = false
    private(set) var problem: Problem?
    /// Only a backup someone started goes on by itself once the server is back.
    private(set) var isByHand = false

    let store: BackupStore
    private let library: any PhotoLibrary
    private let exporter: any PhotoExporter
    private let makeAPI: (SavedSession) -> (any AssetAPI & SettingsAPI)?
    private let cancelBackgroundTasks: () -> Void
    private let makeUploads: (@escaping @Sendable (FinishedUpload) async -> Void) -> UploadSession
    @ObservationIgnored private(set) lazy var uploads = makeUploads { [weak self] in await self?.finished($0) }

    private var session: SavedSession?
    private var last: Task<Void, Never>?
    private var needsAnotherPass = false
    private var wasStartedAgain = false
    private var isShort = false
    private var callersWaiting = 0
    /// How long nothing can be sent before iOS gets the files again, when that isn't the usual time.
    private var patience: Duration?
    private var wasLost = false
    private var wasTriedAgain = false

    init(
        store: BackupStore, library: any PhotoLibrary, exporter: any PhotoExporter,
        makeAPI: @escaping (SavedSession) -> (any AssetAPI & SettingsAPI)?,
        cancelBackgroundTasks: @escaping () -> Void = { BGTaskScheduler.shared.cancelAllTaskRequests() },
        makeUploads: @escaping (@escaping @Sendable (FinishedUpload) async -> Void) -> UploadSession
    ) {
        (self.store, self.library, self.exporter, self.makeAPI, self.makeUploads) = (store, library, exporter, makeAPI, makeUploads)
        self.cancelBackgroundTasks = cancelBackgroundTasks
    }

    /// A short one queues only a few files, and ends instead of waiting for them to upload.
    func start(for session: SavedSession, isShort: Bool = false, isByHand: Bool = true) {
        if !isRunning || !isShort { self.isShort = isShort }
        if !isRunning || isByHand { self.isByHand = isByHand }
        if isRunning {
            // It has listed the library already, and may be about to hear that iOS cut off its request while the app was suspended.
            wasStartedAgain = true
            return
        }
        guard let api = makeAPI(session) else { return }
        self.session = session
        isRunning = true
        problem = nil
        wasTriedAgain = false
        let pass = BackupPass(library: library, exporter: exporter, api: api, store: store, uploads: uploads)
        last = Task { [last] in
            await last?.value
            repeat {
                if Task.isCancelled { return }
                self.problem = nil
                (needsAnotherPass, wasStartedAgain) = (false, false)
                let problem = await self.problem(running: self.isShort ? pass.shortened : pass)
                if Task.isCancelled { return }
                if let problem {
                    self.problem = problem
                } else {
                    wasTriedAgain = false
                    try? await store.finishBackup()
                }
                if Task.isCancelled { return }
            } while needsAnotherPass || wasStartedAgain
            isRunning = false
        }
    }

    /// Returns once the backup is done. Canceling every task that waits for it ends the backup, but not the uploads iOS has.
    func run(for session: SavedSession, isShort: Bool, isByHand: Bool = false) async {
        start(for: session, isShort: isShort, isByHand: isByHand)
        let run = last, (done, end) = AsyncStream.makeStream(of: Void.self)
        Task {
            await run?.value
            end.finish()
        }
        callersWaiting += 1
        // Unlike a task's value, this stops waiting when it's canceled.
        for await _ in done {}
        callersWaiting -= 1
        guard Task.isCancelled, callersWaiting == 0, isRunning, last == run else { return }
        isRunning = false
        run?.cancel()
        await run?.value
    }

    /// Returns once iOS has sent the files it has, or the backup can't go on.
    func waitForUploads(every interval: Duration) async {
        while !Task.isCancelled, problem == nil, (try? await store.uploading().isEmpty) == false || isRunning {
            try? await Task.sleep(for: interval)
        }
    }

    /// Shows how the whole backup is going until the task is canceled.
    func followStatus(for session: SavedSession, show: @MainActor (BackupStatus) -> Void) async {
        let settings = try? await makeAPI(session)?.settings()
        await BackupStatus.follow(settings: settings, store: store, library: library, show: show)
    }

    /// While the server is away, iOS tries the files again without telling the app. This asks the server too, until the task is canceled.
    func watchServer(every interval: Duration = .seconds(10), patience usualPatience: Duration = .seconds(60)) async {
        let start = ContinuousClock.now
        while (try? await Task.sleep(for: interval)) != nil {
            let isWaiting = (try? await store.waitingExports().isEmpty) == false
            guard isWaiting || problem == .notReachable, let session, let api = makeAPI(session) else { continue }
            var isLost = false
            do { _ = try await api.settings() } catch { isLost = (error as? APIError)?.isLostServer == true }
            if Task.isCancelled || self.session != session { continue }
            if isLost {
                problem = .notReachable
                (wasLost, wasTriedAgain, patience) = (true, false, interval)
                continue
            }
            if wasLost {
                wasLost = false
                try? await uploads.endWaits()
            } else if (try? await store.uploading().isEmpty) == false {
                // While the app was suspended, it didn't hear about what was sent.
                let idleTime = min(await uploads.idleTime, .now - start), patience = self.patience ?? usualPatience
                if idleTime >= patience {
                    // The server can need longer than this to answer for a large file, so each time gives it longer.
                    self.patience = max(usualPatience, patience * 2)
                    try? await uploads.startOver()
                }
            }
            // The server can answer this and still fail the backup, which would then never stop starting.
            if problem == .notReachable, !wasTriedAgain {
                problem = nil
                if isByHand { goOn() }
                wasTriedAgain = true
            }
        }
    }

    /// Leaves nothing of the account's backup on the phone. The next `start` waits for that.
    func signOut() {
        cancelBackgroundTasks()
        stop(nil)
        last = Task { [last, store] in
            await last?.value
            try? await store.deleteEverything()
        }
    }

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
            return (error as? APIError)?.isLostServer == true ? .notReachable : .other
        }
    }

    private func finished(_ upload: FinishedUpload) async {
        if upload.status.map({ 200...201 ~= $0 }) == true, !upload.isLostServer { wasTriedAgain = false }
        if upload.isLostServer, problem != .outOfSpace, problem != .signedOut { problem = .notReachable }
        switch try? await UploadAnswers(store: store, exporter: exporter).handle(upload) {
        case .stored where problem == .notReachable:
            problem = nil
            if isByHand { goOn() }
        case .tryAgain: try? await uploads.start()
        case .prepareAgain:
            goOn()
        case .outOfSpace: stop(.outOfSpace)
        case .signedOut: stop(.signedOut)
        case .stored, .failed, nil: break
        }
    }

    private func goOn() {
        needsAnotherPass = true
        if !isRunning, let session { start(for: session, isByHand: isByHand) }
    }
}
