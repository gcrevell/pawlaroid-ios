import BackgroundTasks
import UIKit

/// The backups that run while the app is closed or in the background.
@MainActor
final class BackgroundBackup {
    enum Kind: String, CaseIterable {
        /// About 30 seconds, a few times a day.
        case refresh
        /// Minutes, while the phone is charging and nobody uses it.
        case processing
        /// For as long as it makes progress, which iOS shows in a Live Activity. Only a tap can start it.
        case byHand = "by-hand"

        static let scheduled = [refresh, processing]

        /// `Info.plist` lists them all. iOS takes one that starts by hand only with the app's own bundle ID.
        var identifier: String { "\(self == .byHand ? Bundle.main.bundleIdentifier ?? "" : "com.pawlaroid.Pawlaroid").\(rawValue)" }

        var request: BGTaskRequest {
            switch self {
            case .refresh:
                let request = BGAppRefreshTaskRequest(identifier: identifier)
                request.earliestBeginDate = .now + 4 * 60 * 60
                return request
            case .processing:
                let request = BGProcessingTaskRequest(identifier: identifier)
                request.requiresNetworkConnectivity = true
                request.requiresExternalPower = true
                request.earliestBeginDate = .now + 60 * 60
                return request
            case .byHand:
                return BGContinuedProcessingTaskRequest(identifier: identifier, title: BackupStatus.State.backingUp.title, subtitle: "Looking for new photos")
            }
        }
    }

    private let model: AppModel
    private let progress: UploadProgress
    private let canSeePhotos: () -> Bool
    private let isAppActive: () -> Bool
    private let submit: @Sendable (Kind) async throws -> Void

    init(
        model: AppModel, progress: UploadProgress = UploadProgress(), canSeePhotos: @escaping () -> Bool = { PhotoAccess().canSeePhotos },
        isAppActive: @escaping () -> Bool = { UIApplication.shared.applicationState == .active },
        submit: @escaping @Sendable (Kind) async throws -> Void = { @concurrent in try await BGTaskScheduler.shared.submitTaskRequest($0.request) }
    ) {
        self.progress = progress
        (self.model, self.canSeePhotos, self.isAppActive, self.submit) = (model, canSeePhotos, isAppActive, submit)
    }

    /// iOS wants this before the app finishes launching.
    func register() {
        for kind in Kind.allCases {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: kind.identifier, using: .main) { task in
                MainActor.assumeIsolated { self.handle(task, kind) }
            }
        }
    }

    /// Replaces the ones that are scheduled already.
    func schedule(_ kinds: [Kind] = Kind.scheduled) async {
        guard case .signedIn = model.phase else { return }
        for kind in kinds { try? await submit(kind) }
    }

    /// The backup doesn't wait for iOS, which can turn the task down. It then lasts only while the app is open.
    func startByHand() async {
        model.startBackup()
        try? await submit(.byHand)
    }

    /// Returns whether everything was uploaded. Canceling its task works as it does for `run`.
    func runByHand(every interval: Duration = .seconds(1), show: @escaping (BackupStatus, _ done: Int, _ total: Int) -> Void) async -> Bool {
        guard case .signedIn(let session) = model.phase, let backup = model.backup, canSeePhotos() else { return false }
        let shown = ShownStatus()
        let following = Task { await backup.followStatus(for: session) { shown.status = $0 } }
        let showing = Task {
            while !Task.isCancelled {
                if let status = shown.status {
                    let (done, total) = await progress.percents(for: status, in: backup.store)
                    show(status, done, total)
                }
                try? await Task.sleep(for: interval)
            }
        }
        defer { [following, showing].forEach { $0.cancel() } }
        await backup.run(for: session, isShort: false, isByHand: true)
        await backup.waitForUploads(every: interval)
        return !Task.isCancelled && backup.problem == nil
    }

    /// Canceling its task puts back the photo being prepared, and iOS goes on with the uploads it has.
    func run(_ kind: Kind) async {
        await schedule([kind])
        guard case .signedIn(let session) = model.phase, let backup = model.backup, canSeePhotos() else { return }
        await backup.run(for: session, isShort: kind == .refresh)
        // Its time can run out while someone waits for a backup they started.
        if Task.isCancelled, isAppActive(), backup.isByHand { model.startBackup() }
        if backup.problem == .signedOut { await model.checkSession() }
    }

    private func handle(_ task: BGTask, _ kind: Kind) {
        let work = Task {
            if let task = task as? BGContinuedProcessingTask {
                let isDone = await runByHand { status, done, total in
                    task.progress.totalUnitCount = Int64(total)
                    task.progress.completedUnitCount = max(task.progress.completedUnitCount, Int64(done))
                    task.updateTitle(task.title, subtitle: "\(status[.uploaded].formatted()) of \(status.total.formatted()) photos")
                }
                if isDone { task.updateTitle(BackupStatus.State.backedUp.title, subtitle: "") }
                task.setTaskCompleted(success: isDone)
            } else {
                await run(kind)
                task.setTaskCompleted(success: !Task.isCancelled)
            }
        }
        task.expirationHandler = { work.cancel() }
    }
}
