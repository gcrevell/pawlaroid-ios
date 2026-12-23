import SatelliteNebula
import SwiftUI

struct SignedInView: View {
    let session: SavedSession
    let connection: AppModel.Connection?
    @Environment(AppModel.self) private var model
    @State private var isConfirmingSignOut = false
    private let deviceName = DeviceModel.defaultName

    private var shownAddress: String { session.origin.withoutScheme }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Hero(subtitle: "This \(deviceName) backs up its photos to your server.")
                VStack(spacing: 12) {
                    Card("Server", systemImage: "server.rack", tint: .syntaxCyan, pill: pill) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.origin).font(.callout.monospaced())
                            if case .connected(let version) = connection {
                                Text("Pawlaroid \(version)").font(.subheadline).foregroundStyle(Color.textSecondary)
                            }
                        }
                    }
                    Card("Account", systemImage: "person", tint: .accentColor) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Signed in as \(session.username)").font(.body)
                            Button { isConfirmingSignOut = true } label: {
                                Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                            .buttonStyle(GrayCapsuleButtonStyle(tint: .stateError))
                            .padding(.top, 14)
                            .confirmationDialog("Sign out of \(shownAddress)?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
                                Button("Sign out", role: .destructive) { Task { await model.signOut() } }
                            }
                            Text("Backups from this \(deviceName) stop. Photos already on the server stay there.")
                                .font(.footnote).foregroundStyle(Color.textMuted)
                                .padding(.horizontal, 4)
                                .padding(.top, 8)
                        }
                    }
                    Card("This \(deviceName)", systemImage: deviceName == "iPad" ? "ipad" : "iphone", tint: .syntaxTeal) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(session.deviceName).font(.body)
                            Text("How this \(deviceName) appears on the Devices page.")
                                .font(.footnote).foregroundStyle(Color.textMuted)
                                .padding(.horizontal, 4)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .readableColumn()
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.surfacePage)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var pill: Pill? {
        switch connection {
        case .connected: Pill("Connected", tone: .stateSuccess)
        case .notReachable: Pill("Not reachable", tone: .stateWarning)
        case nil: nil
        }
    }
}

private let alexSession = SavedSession(origin: "http://192.168.1.20:7875", token: "token", username: "alex", deviceId: 1, deviceName: "Work iPhone")

#Preview("Connected") {
    SignedInView(session: alexSession, connection: .connected(version: "2026.11.3"))
        .environment(AppModel(sessionStore: KeychainSessionStore()))
}

#Preview("Not reachable") {
    SignedInView(session: alexSession, connection: .notReachable)
        .environment(AppModel(sessionStore: KeychainSessionStore()))
}
