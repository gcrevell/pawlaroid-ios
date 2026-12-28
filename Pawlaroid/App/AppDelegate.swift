import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// The only one, since a store tells nobody about changes made by another. Nil when its file can't be opened.
    private(set) lazy var store = try? BackupStore()
    let progress = UploadProgress()
    private(set) lazy var model = AppModel(sessionStore: KeychainSessionStore(), backup: backup)
    private(set) lazy var background = BackgroundBackup(model: model, progress: progress)
    private lazy var backup = store.map { [progress] store in
        Backup(
            store: store, library: DevicePhotoLibrary(),
            exporter: AssetExporter(folder: store.exports) { share in Task { @MainActor in progress.downloaded = share } },
            makeAPI: { session in URL(string: session.origin).map { APIClient(origin: $0, token: session.token) } },
            makeUploads: { finished in
                UploadSession(store: store, sessionStore: KeychainSessionStore(), sent: { await progress.record($0, bytes: $1) }) {
                    await finished($0)
                    await progress.forget($0.upload)
                }
            }
        )
    }

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        background.register()
        return true
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void
    ) {
        guard let backup else { return completionHandler() }
        backup.uploads.wake(done: completionHandler)
    }
}

extension EnvironmentValues {
    @Entry var backupStore: BackupStore?
    @Entry var backgroundBackup: BackgroundBackup?
}
