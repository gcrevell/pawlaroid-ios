import SatelliteNebula
import SwiftUI

struct SettingsView: View {
    let session: SavedSession
    let connection: AppModel.Connection?
    let serverVersion: String?
    @Environment(AppModel.self) private var model
    @State private var isConfirmingSignOut = false
    private let deviceName = DeviceModel.defaultName
    private let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    private var shownAddress: String { session.origin.withoutScheme }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                backupSettings
                facts.padding(.top, 16)
                signOut.padding(.top, 16)
                Text("Backups from this \(deviceName) stop. Photos already on the server stay there.")
                    .font(.footnote).foregroundStyle(Color.textMuted)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
            .padding(16)
            .readableColumn()
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.surfacePage)
        .navigationTitle("Settings")
        .toolbarTitleDisplayMode(.large)
    }

    private var backupSettings: some View {
        NavigationLink { BackupSettingsView() } label: {
            HStack(spacing: 0) {
                SettingsRow("Backup settings", systemImage: "tray.and.arrow.up", tint: .accentColor, hasSeparator: false) {}
                Image(systemName: "chevron.right")
                    .font(.footnote.bold()).foregroundStyle(Color.borderMuted)
                    .padding(.trailing, 16)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 64)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(Color.surfacePanel, in: .rect(cornerRadius: CornerRadius.card))
    }

    private var facts: some View {
        VStack(spacing: 0) {
            SettingsRow("Server", systemImage: "server.rack", tint: .syntaxCyan, detail: Text(shownAddress).monospaced(), hasSeparator: false) { pill }
            if let serverVersion {
                SettingsRow("Server version", systemImage: "tag", tint: .syntaxCyan, value: serverVersion)
            }
            if let appVersion {
                SettingsRow("App version", systemImage: "macwindow", tint: .syntaxPeriwinkle, value: appVersion)
            }
            SettingsRow("Account", systemImage: "person", tint: .accentColor, value: session.username)
            SettingsRow("Name on the Devices page", systemImage: deviceName == "iPad" ? "ipad" : "iphone", tint: .syntaxTeal, value: session.deviceName)
        }
        .background(Color.surfacePanel, in: .rect(cornerRadius: CornerRadius.card))
    }

    private var signOut: some View {
        Button { isConfirmingSignOut = true } label: {
            Text("Sign out")
                .foregroundStyle(Color.stateError)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(Color.surfacePanel, in: .rect(cornerRadius: CornerRadius.card))
        .confirmationDialog("Sign out of \(shownAddress)?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await model.signOut() } }
        }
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
    NavigationStack {
        SettingsView(session: alexSession, connection: .connected(version: "2026.11.3"), serverVersion: "2026.11.3")
    }
    .environment(AppModel(sessionStore: KeychainSessionStore()))
}

#Preview("Not reachable") {
    NavigationStack {
        SettingsView(session: alexSession, connection: .notReachable, serverVersion: "2026.11.3")
    }
    .environment(AppModel(sessionStore: KeychainSessionStore()))
}
