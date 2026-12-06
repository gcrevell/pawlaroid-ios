import SwiftUI

struct SignedInView: View {
    let session: SavedSession
    private let deviceName = DeviceModel.defaultName

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Hero(subtitle: "This \(deviceName) backs up its photos to your server.")
                VStack(spacing: 12) {
                    InfoCard(symbol: "server.rack", tint: .syntaxCyan, title: "Server") {
                        Text(session.origin).font(.callout.monospaced())
                    }
                    InfoCard(symbol: "person", tint: .accentColor, title: "Account") {
                        Text("Signed in as \(session.username)").font(.body)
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
    }
}

private struct InfoCard<Content: View>: View {
    let symbol: String
    let tint: Color
    let title: String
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
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            }
            .frame(minHeight: badgeSize)
            content
        }
        .padding(.init(top: 12, leading: 16, bottom: 16, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surfacePanel, in: .rect(cornerRadius: 26))
    }
}

#Preview {
    SignedInView(session: SavedSession(origin: "http://192.168.1.20:7875", token: "token", username: "alex", deviceId: 1, deviceName: "Work iPhone"))
}
