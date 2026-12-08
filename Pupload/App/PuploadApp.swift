import SwiftUI

@main
struct PuploadApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            Group {
                switch model.phase {
                case .setup: SetupView()
                }
            }
            .environment(model)
        }
    }
}
