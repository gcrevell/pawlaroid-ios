import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    private lazy var uploads = try? UploadSession(store: BackupStore(), sessionStore: KeychainSessionStore()) { _ in }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void
    ) {
        guard let uploads else { return completionHandler() }
        uploads.wake(done: completionHandler)
    }
}
