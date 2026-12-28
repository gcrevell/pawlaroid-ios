import BackgroundTasks
import UIKit

/// The backups iOS runs while the app is closed.
@MainActor
final class BackgroundBackup {
    enum Kind: String, CaseIterable {
        /// About 30 seconds, a few times a day.
        case refresh
        /// Minutes, while the phone is charging and nobody uses it.
        case processing

        /// `Info.plist` lists both.
        var identifier: String { "com.pawlaroid.Pawlaroid.\(rawValue)" }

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
            }
        }
    }

    private let model: AppModel
    private let canSeePhotos: () -> Bool
    private let isAppActive: () -> Bool
    private let submit: @Sendable (Kind) async throws -> Void

    init(
        model: AppModel, canSeePhotos: @escaping () -> Bool = { PhotoAccess().canSeePhotos },
        isAppActive: @escaping () -> Bool = { UIApplication.shared.applicationState == .active },
        submit: @escaping @Sendable (Kind) async throws -> Void = { @concurrent in try await BGTaskScheduler.shared.submitTaskRequest($0.request) }
    ) {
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
    func schedule(_ kinds: [Kind] = Kind.allCases) async {
        guard case .signedIn = model.phase else { return }
        for kind in kinds { try? await submit(kind) }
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
            await run(kind)
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { work.cancel() }
    }
}
