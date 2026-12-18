import SatelliteNebula
import SwiftUI

struct GrayCapsuleButtonStyle: ButtonStyle {
    var tint: Color = .accentColor

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 20)
            .background(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.08), in: .capsule)
            .contentShape(.capsule)
    }
}
