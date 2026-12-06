import SwiftUI

struct AccountCard: View {
    @Environment(AppModel.self) private var model
    var username: FocusState<Bool>.Binding
    var password: FocusState<Bool>.Binding
    var deviceName: FocusState<Bool>.Binding

    var body: some View {
        let isOpen = model.step == .account
        StepCard(step: 2, title: "Account", aside: isOpen ? nil : "Password or QR code", status: isOpen ? .open : .dimmed) {
            fields
        }
    }

    private var fields: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 8) {
            FormField("Username", isFocused: username) {
                TextField("", text: $model.username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .onSubmit { password.wrappedValue = true }
            }
            FormField("Password", isFocused: password) {
                SecureField("", text: $model.password)
                    .textContentType(.password)
                    .submitLabel(.next)
                    .onSubmit { deviceName.wrappedValue = true }
            }
        }
    }
}
