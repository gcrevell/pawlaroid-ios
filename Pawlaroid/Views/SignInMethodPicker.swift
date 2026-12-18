import SatelliteNebula
import SwiftUI

/// Password and QR code, side by side, or one above the other at accessibility text sizes. SwiftUI's
/// segmented `Picker` drops the icons and doesn't grow with Dynamic Type.
struct SignInMethodPicker: View {
    @Binding var selection: AppModel.SignInMethod
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace

    private let methods: [(method: AppModel.SignInMethod, title: String, systemImage: String)] = [
        (.password, "Password", "key"), (.qrCode, "QR code", "qrcode"),
    ]

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(methods, id: \.title) { segment($0.method, $0.title, $0.systemImage) }
        }
        .padding(2)
        .background(.primary.opacity(0.08), in: .rect(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sign in with")
    }

    private func segment(_ method: AppModel.SignInMethod, _ title: String, _ systemImage: String) -> some View {
        let isChosen = selection == method
        return Button {
            withAnimation(reduceMotion ? nil : .smooth) { selection = method }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage).accessibilityHidden(true)
                Text(title)
            }
            .font(.subheadline.weight(isChosen ? .semibold : .medium))
            .foregroundStyle(isChosen ? Color.primary : Color.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if isChosen {
                    RoundedRectangle(cornerRadius: 22)
                        .fill(colorScheme == .dark ? Color.primary.opacity(0.18) : Color.surfacePanel)
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.17 : 0.1), radius: 4, y: 2)
                        .matchedGeometryEffect(id: "chosen", in: namespace)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

#Preview {
    @Previewable @State var selection = AppModel.SignInMethod.password
    SignInMethodPicker(selection: $selection)
        .padding(16)
        .background(Color.surfacePanel)
}
