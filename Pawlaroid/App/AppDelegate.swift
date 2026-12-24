import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// The only one, since a store tells nobody about changes made by another. Nil when its file can't be opened.
    private(set) lazy var store = try? BackupStore()
    private lazy var uploads = store.map { UploadSession(store: $0, sessionStore: KeychainSessionStore()) { _ in } }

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
