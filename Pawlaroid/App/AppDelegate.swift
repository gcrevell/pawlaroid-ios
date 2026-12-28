import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// The only one, since a store tells nobody about changes made by another. Nil when its file can't be opened.
    private(set) lazy var store = try? BackupStore()
    let progress = UploadProgress()
    private lazy var uploads = store.map { [progress] in
        UploadSession(store: $0, sessionStore: KeychainSessionStore(), sent: { await progress.record($0, bytes: $1) }) { await progress.forget($0.upload) }
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void
    ) {
        guard let uploads else { return completionHandler() }
        uploads.wake(done: completionHandler)
    }
}

extension EnvironmentValues {
    @Entry var backupStore: BackupStore?
}
