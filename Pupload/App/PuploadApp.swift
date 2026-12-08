import SwiftUI

@main
struct PuploadApp: App {
    @State private var model = AppModel(sessionStore: KeychainSessionStore())

    var body: some Scene {
        WindowGroup {
            Group {
                switch model.phase {
                case .setup: SetupView()
                case .signedIn(let session): SignedInView(session: session, connection: model.connection)
                }
            }
            .environment(model)
        }
    }
}
