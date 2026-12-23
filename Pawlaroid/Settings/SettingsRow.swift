import SatelliteNebula
import SwiftUI

private let unhyphenated = Locale.Language(identifier: "zxx")  // no linguistic content, so a value never wraps with a hyphen it doesn't have

struct SettingsRow<Trailing: View>: View {
    let name: String
    let systemImage: String
    let tint: Color
    let detail: Text?
    let hasSeparator: Bool
    let trailing: Trailing

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric private var tileSize = 30.0

    private var stacksTile: Bool { dynamicTypeSize.isAccessibilitySize }

    init(_ name: String, systemImage: String, tint: Color, detail: Text? = nil, hasSeparator: Bool = true, @ViewBuilder trailing: () -> Trailing) {
        self.name = name
        self.systemImage = systemImage
        self.tint = tint
        self.detail = detail
        self.hasSeparator = hasSeparator
        self.trailing = trailing()
    }

    var body: some View {
        let layout = stacksTile ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            IconBadge(systemImage, tint: tint, shape: .tile)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { text; Spacer(minLength: 12); trailing }
                VStack(alignment: .leading, spacing: 2) { text; trailing }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 54)
        .accessibilityElement(children: .combine)
        .overlay(alignment: .top) {
            if hasSeparator {
                Color.borderDefault.frame(height: 0.5).padding(.leading, stacksTile ? 16 : 16 + tileSize + 12).padding(.trailing, 16)
            }
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name)
            detail?.typesettingLanguage(unhyphenated).font(.subheadline).foregroundStyle(Color.textSecondary)
        }
    }
}

extension SettingsRow where Trailing == Text {
    init(_ name: String, systemImage: String, tint: Color, value: String) {
        self.init(name, systemImage: systemImage, tint: tint) {
            Text(value).typesettingLanguage(unhyphenated).foregroundStyle(Color.textSecondary).monospacedDigit()
        }
    }
}
