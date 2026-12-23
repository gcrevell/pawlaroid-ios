import SatelliteNebula
import SwiftUI

struct UploadsView: View {
    let session: SavedSession
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var photoAccess = PhotoAccess()

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let problem = photoAccess.problem {
                    PhotoAccessCard(problem: problem)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
            }
            .readableColumn()
        }
        .background(Color.surfacePage)
        .navigationTitle("Uploads")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            NavigationLink {
                SettingsView(session: session, connection: model.connection, serverVersion: model.serverVersion)
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await photoAccess.update() }
        }
    }
}

#Preview {
    NavigationStack {
        UploadsView(session: SavedSession(origin: "http://192.168.1.20:7875", token: "token", username: "alex", deviceId: 1, deviceName: "Work iPhone"))
    }
    .environment(AppModel(sessionStore: KeychainSessionStore()))
}
