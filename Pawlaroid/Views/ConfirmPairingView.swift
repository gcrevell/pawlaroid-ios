import SatelliteNebula
import SwiftUI

struct ConfirmPairingView: View {
    let server: AppModel.CheckedServer
    let answer: SignInAnswer
    let saveFailed: Bool
    let backUp: () -> Void
    let decline: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var questionIsFocused: Bool
    private let deviceName = DeviceModel.defaultName

    private var isWide: Bool { sizeClass == .regular }
    private var pinsActions: Bool { !isWide && !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                PawlaroidMark(size: isWide ? 80 : 72)
                question.padding(.top, 20)
                summary.padding(.top, 24)
                note.padding(.top, 16)
                if saveFailed {
                    Callout(.error, title: "Couldn't save the sign-in", message: "Pawlaroid couldn't save it on this \(deviceName). Try Back up again.")
                        .padding(.top, 16)
                }
                if !pinsActions { actions.padding(.top, 28) }
            }
            .frame(maxWidth: isWide ? 460 : .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            if pinsActions {
                actions
                    .padding(.horizontal, 20)
                    .padding(.top, 22)
                    .padding(.bottom, 10)
                    .background(LinearGradient(stops: [.init(color: Color.surfacePage.opacity(0), location: 0), .init(color: Color.surfacePage, location: 0.3)], startPoint: .top, endPoint: .bottom))
            }
        }
        .background {
            ZStack {
                Color.surfacePage
                EllipticalGradient(colors: [Color.accentColor.opacity(0.16), .clear], center: .top, startRadiusFraction: 0, endRadiusFraction: 0.9)
                    .containerRelativeFrame(.vertical, alignment: .top) { height, _ in height * 0.38 }
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .ignoresSafeArea()
        }
        .task { questionIsFocused = true }
    }

    private var question: some View {
        VStack(spacing: 0) {
            Text("Back up to")
            Text(server.address.origin.replacing("//", with: "//\u{2060}"))
                .font(.title2.monospaced().weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 4)
                .padding(.bottom, 2)
            Text("as \(answer.user.username)?")
        }
        .font(.title.bold())
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Back up to \(server.address.origin) as \(answer.user.username)?")
        .accessibilityAddTraits(.isHeader)
        .accessibilityFocused($questionIsFocused)
    }

    private var summary: some View {
        VStack(spacing: 0) {
            SummaryRow(symbol: "server.rack", tint: .syntaxCyan, label: "Server", value: server.address.origin, sub: "Pawlaroid \(server.info.version)", isMono: true, hasSeparator: false)
            SummaryRow(symbol: "person", tint: .accentColor, label: "Account", value: answer.user.username)
            SummaryRow(symbol: deviceName == "iPad" ? "ipad" : "iphone", tint: .syntaxTeal, label: "This \(deviceName)", value: answer.device.name)
        }
        .background(Color.surfacePanel, in: .rect(cornerRadius: CornerRadius.card))
    }

    private var note: some View {
        Text("This \(deviceName)'s photos will be copied to this server. Only back up if you just signed in, or paired from your own Devices page.")
            .font(.subheadline)
            .foregroundStyle(Color.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button(action: backUp) {
                Label("Back up", systemImage: "icloud.and.arrow.up").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
            .tint(.accentPrimaryDeep)
            Button("Don't back up", action: decline)
                .buttonStyle(.grayCapsule)
            Text("Don't back up signs this \(deviceName) out of the server again.")
                .font(.footnote)
                .foregroundStyle(Color.textMuted)
                .multilineTextAlignment(.center)
                .padding(.top, 2)
                .padding(.horizontal, 24)
        }
    }
}

private extension ConfirmPairingView {
    static func sample(_ origin: String = "http://192.168.1.20:7875", device: String = "Work iPhone", saveFailed: Bool = false) -> ConfirmPairingView {
        ConfirmPairingView(
            server: .init(address: try! ServerAddress(origin), info: ServerInfo(version: "2026.11.3", setupNeeded: false)),
            answer: SignInAnswer(
                user: User(id: 1, username: "alex", isAdmin: true, createdAt: "2026-11-01T09:00:00.000Z"),
                token: "token", device: .init(id: 7, name: device)),
            saveFailed: saveFailed, backUp: {}, decline: {})
    }
}

#Preview { ConfirmPairingView.sample() }

#Preview("Long host") { ConfirmPairingView.sample("https://a-very-long-subdomain-name.pawlaroid.example.com") }

#Preview("Save failed") { ConfirmPairingView.sample(saveFailed: true) }
