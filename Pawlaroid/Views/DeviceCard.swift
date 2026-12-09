import SwiftUI

struct DeviceCard: View {
    @Environment(AppModel.self) private var model
    let defaultName: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        let isReached = model.step == .account
        StepCard(step: 3, title: "This \(defaultName)", aside: isReached ? nil : "Its name", status: isReached ? .reached : .dimmed) {
            field
        }
    }

    private var field: some View {
        @Bindable var model = model
        let help = "How this \(defaultName) appears on the Devices page."
        return VStack(alignment: .leading, spacing: 8) {
            FormField("Device name", isFocused: isFocused) {
                TextField("", text: $model.deviceName)
                    .submitLabel(.go)
                    .onSubmit { if model.canSignIn { Task { await model.signIn() } } }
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
