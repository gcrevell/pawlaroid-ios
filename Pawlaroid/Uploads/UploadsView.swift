import SatelliteNebula
import SwiftUI

struct UploadsView: View {
    let session: SavedSession
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {}
            .background(Color.surfacePage)
            .navigationTitle("Uploads")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                NavigationLink {
                    SignedInView(session: session, connection: model.connection)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
    }
}

#Preview {
    NavigationStack {
        UploadsView(session: SavedSession(origin: "http://192.168.1.20:7875", token: "token", username: "alex", deviceId: 1, deviceName: "Work iPhone"))
    }
    .environment(AppModel(sessionStore: KeychainSessionStore()))
}
