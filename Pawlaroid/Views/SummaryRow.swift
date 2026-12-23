import SatelliteNebula
import SwiftUI

struct SummaryRow: View {
    let symbol: String
    let tint: Color
    let label: String
    let value: String
    var sub: String?
    var isMono = false
    var hasSeparator = true

    @ScaledMetric private var badgeSize = 30.0

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: badgeSize, height: badgeSize)
                .background(tint.opacity(0.15), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.footnote.weight(.semibold)).foregroundStyle(Color.textMuted)
                Text(value).font(isMono ? .callout.monospaced().weight(.medium) : .body.weight(.semibold))
                if let sub { Text(sub).font(.subheadline).foregroundStyle(Color.textSecondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 64)
        .accessibilityElement(children: .combine)
        .overlay(alignment: .top) {
            if hasSeparator { Color.borderDefault.frame(height: 0.5).padding(.leading, 16 + badgeSize + 14) }
        }
    }
}
