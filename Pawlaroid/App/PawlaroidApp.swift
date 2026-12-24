import SwiftUI

@main
struct PawlaroidApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var model = AppModel(sessionStore: KeychainSessionStore())

    var body: some Scene {
        WindowGroup {
            Group {
                switch model.phase {
                case .setup: SetupView()
                case .confirmPairing(let server, let answer):
                    ConfirmPairingView(
                        server: server, answer: answer, saveFailed: model.saveFailed,
                        backUp: model.confirm, decline: { Task { await model.decline() } })
                case .signedIn(let session): SignedInRoot(session: session)
                }
            }
            .environment(model)
            .environment(\.backupStore, appDelegate.store)
            .environment(appDelegate.progress)
            .onOpenURL { url in Task { await model.open(url) } }
        }
    }
}
