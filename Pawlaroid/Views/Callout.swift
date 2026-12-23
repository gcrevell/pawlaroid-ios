import SatelliteNebula
import SwiftUI

/// An error, a warning or a tip. An error or warning is read out by VoiceOver, which moves to it,
/// when it appears or its text changes. Pass `announces: false` for one that's already there when
/// the page opens. A tip is never read out.
struct Callout: View {
    enum Variant {
        case error, warning, tip

        var name: String {
            switch self {
            case .error: "Error"
            case .warning: "Warning"
            case .tip: "Tip"
            }
        }

        var defaultSystemImage: String {
            switch self {
            case .error: "exclamationmark.circle"
            case .warning: "exclamationmark.triangle"
            case .tip: "qrcode"
            }
        }

        var tone: Color {
            switch self {
            case .error: .stateError
            case .warning: .stateWarning
            case .tip: .accentColor
            }
        }
    }

    let variant: Variant
    let title: String?
    let message: String
    let systemImage: String
    let photo: Data?
    let announces: Bool

    @ScaledMetric(relativeTo: .subheadline) private var iconSize = 20.0
    @ScaledMetric(relativeTo: .subheadline) private var tileSize = 30.0
    @ScaledMetric(relativeTo: .subheadline) private var tileIconSize = 18.0
    @AccessibilityFocusState private var isFocused: Bool

    init(_ variant: Variant, title: String? = nil, message: String, systemImage: String? = nil, photo: Data? = nil, announces: Bool = true) {
        self.variant = variant
        self.title = title
        self.message = message
        self.systemImage = systemImage ?? variant.defaultSystemImage
        self.photo = photo
        self.announces = announces
    }

    var body: some View {
        Group {
            if variant == .tip { tip } else { box }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityFocused($isFocused)
        .task(id: label) {
            guard announces, variant != .tip else { return }
            isFocused = true
            AccessibilityNotification.Announcement(label).post()
        }
    }

    private var label: String {
        "\(variant.name): " + (title.map { "\($0). \(message)" } ?? message)
    }

    private var box: some View {
        HStack(alignment: .top, spacing: 10) {
            if let photo { PhotoThumbnail(data: photo) } else { icon(iconSize).padding(.top, 1) }
            text
        }
        .padding(.init(top: 12, leading: 14, bottom: 13, trailing: 14))
        .background(variant.tone.opacity(0.15), in: .rect(cornerRadius: 16))
    }

    private var tip: some View {
        HStack(alignment: .top, spacing: 12) {
            icon(tileIconSize)
                .frame(width: tileSize, height: tileSize)
                .background(variant.tone.opacity(0.18), in: .rect(cornerRadius: 8))
                .padding(.top, 1)
            text.foregroundStyle(Color.textSecondary)
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title { Text(title).fontWeight(.semibold).foregroundStyle(variant.tone) }
            Text(message)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func icon(_ size: Double) -> some View {
        Image(systemName: systemImage)
            .resizable().scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(variant.tone)
            .accessibilityHidden(true)
    }
}

private struct PhotoThumbnail: View {
    let data: Data
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(Color.textMuted)
            }
        }
        .frame(width: 60, height: 60)
        .background(.primary.opacity(0.08))
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
        .task(id: data) { image = await thumbnail() }
    }

    private func thumbnail() async -> UIImage? {
        guard let photo = UIImage(data: data), photo.size.width > 0, photo.size.height > 0 else { return nil }
        let scale = 180 / min(photo.size.width, photo.size.height)
        return await photo.byPreparingThumbnail(ofSize: .init(width: photo.size.width * scale, height: photo.size.height * scale))
    }
}

#Preview {
    VStack(spacing: 16) {
        Callout(.error, title: "Use https for pi.lan", message: "Plain http only works for a local address, like 192.168.1.20 or pi.local. Use your Pi's IP address instead, or set up https.", systemImage: "lock.open")
        Callout(.error, message: "Too many failed sign-ins. Try again in 15 minutes.", systemImage: "clock")
        Callout(.warning, title: "Pawlaroid needs its first account", message: "This server has no accounts yet. Create one with the setup code from the server's log, then sign in here.", systemImage: "person")
        Callout(.tip, message: "Have Pawlaroid's Devices page open? Point the Camera app at its QR code and Pawlaroid fills all of this in.")
    }
    .padding()
}
