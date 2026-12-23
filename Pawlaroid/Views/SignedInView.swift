import SatelliteNebula
import SwiftUI

struct SignedInView: View {
    let session: SavedSession
    let connection: AppModel.Connection?
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var isConfirmingSignOut = false
    private let deviceName = DeviceModel.defaultName

    private var shownAddress: String { session.origin.withoutScheme }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Hero(subtitle: "This \(deviceName) backs up its photos to your server.")
                VStack(spacing: 12) {
                    InfoCard(symbol: "server.rack", tint: .syntaxCyan, title: "Server", pill: pill) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.origin).font(.callout.monospaced())
                            if case .connected(let version) = connection {
                                Text("Pawlaroid \(version)").font(.subheadline).foregroundStyle(Color.textSecondary)
                            }
                        }
                    }
                    InfoCard(symbol: "person", tint: .accentColor, title: "Account") {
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
                    InfoCard(symbol: deviceName == "iPad" ? "ipad" : "iphone", tint: .syntaxTeal, title: "This \(deviceName)") {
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
        .background {
            Color.clear
                .alert(
                    "Pair with \(model.replacingLink?.server.origin.withoutScheme ?? "") instead?",
                    isPresented: .init(get: { model.replacingLink != nil }, set: { _ in }), presenting: model.replacingLink
                ) { link in
                    Button("Pair") { Task { await model.replaceServer(link) } }
                    Button("Cancel", role: .cancel) { model.keepServer() }
                } message: { _ in
                    Text("Pawlaroid backs up to one server at a time, so pairing signs this \(deviceName) out of \(shownAddress).")
                }
                .id(model.replacingLink.map { $0.server.origin + $0.code.value })
        }
        .alert(
            model.linkProblem?.title ?? "", isPresented: .init(get: { model.linkProblem != nil }, set: { if !$0 { model.dismissLinkProblem() } }),
            presenting: model.linkProblem
        ) { _ in
            Button("OK") {}
        } message: {
            Text($0.message)
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await model.checkSession() }
        }
    }

    private var pill: StatusPill? {
        switch connection {
        case .connected: .init(text: "Connected", tone: .stateSuccess)
        case .notReachable: .init(text: "Not reachable", tone: .stateWarning)
        case nil: nil
        }
    }
}

private struct InfoCard<Content: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    var pill: StatusPill?
    @ViewBuilder let content: Content

    @ScaledMetric private var badgeSize = 28.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.subheadline.bold())
                    .foregroundStyle(tint)
                    .frame(width: badgeSize, height: badgeSize)
                    .background(tint.opacity(0.15), in: .circle)
                    .accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack { heading; Spacer(minLength: 8); if let pill { pill } }
                    VStack(alignment: .leading) { heading; if let pill { pill } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: badgeSize)
            content
        }
        .padding(.init(top: 12, leading: 16, bottom: 16, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surfacePanel, in: .rect(cornerRadius: 26))
    }

    private var heading: some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }
}

private struct StatusPill: View {
    let text: String
    let tone: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tone).frame(width: 6, height: 6)
            Text(text).font(.footnote.weight(.semibold)).foregroundStyle(tone)
        }
        .padding(.init(top: 1, leading: 9, bottom: 1, trailing: 9))
        .background(tone.opacity(0.15), in: .capsule)
        .fixedSize()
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
