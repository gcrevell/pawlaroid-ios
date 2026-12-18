import SatelliteNebula
import SwiftUI

struct DeviceCard: View {
    @Environment(AppModel.self) private var model
    let defaultName: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        let isReached = model.step == .account
        let isLink = model.pairingLink != nil
        StepCard(step: 3, title: "This \(defaultName)", aside: isReached || isLink ? nil : "Its name", status: isLink ? .open : isReached ? .reached : .dimmed) {
            field
        }
    }

    private var field: some View {
        @Bindable var model = model
        let help = model.pairingLink == nil
            ? "How this \(defaultName) appears on the Devices page."
            : "Pairing adds this \(defaultName) to the Devices page with this name, so check it now."
        return VStack(alignment: .leading, spacing: 8) {
            FormField("Device name", isFocused: isFocused) {
                TextField("", text: $model.deviceName)
                    .submitLabel(.go)
                    .onSubmit { if model.canSubmit { Task { await model.submit() } } }
                    .accessibilityHint(help)
            }
            Text(help)
                .font(.footnote)
                .foregroundStyle(Color.textMuted)
                .padding(.horizontal, 4)
                .accessibilityHidden(true)
        }
    }
}
