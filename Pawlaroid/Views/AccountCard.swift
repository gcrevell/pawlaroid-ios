import SwiftUI

struct AccountCard: View {
    static let problemID = "sign-in-problem"

    @Environment(AppModel.self) private var model
    var usernameFocused: FocusState<Bool>.Binding
    var passwordFocused: FocusState<Bool>.Binding
    var deviceNameFocused: FocusState<Bool>.Binding

    var body: some View {
        let isOpen = model.step == .account
        StepCard(step: 2, title: "Account", aside: isOpen ? nil : "Password or QR code", status: isOpen ? .open : .dimmed) {
            content
        }
    }

    private var content: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 12) {
            SignInMethodPicker(selection: $model.signInMethod).disabled(model.isSigningIn)
            switch model.signInMethod {
            case .password: fields
            case .qrCode: qrCode
            }
        }
    }

    private var qrCode: some View {
        VStack(alignment: .leading, spacing: 12) {
            CameraAppPicture()
            Text("Open the Camera app and point it at the QR code on Pawlaroid's Devices page, then tap Open in Pawlaroid.")
                .font(.subheadline)
                .padding(.horizontal, 4)
        }
    }

    private var fields: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 8) {
            FormField("Username", isFocused: usernameFocused) {
                TextField("", text: $model.username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .onSubmit { passwordFocused.wrappedValue = true }
            }
            FormField("Password", isFocused: passwordFocused) {
                SecureField("", text: $model.password)
                    .textContentType(.password)
                    .submitLabel(.next)
                    .onSubmit { deviceNameFocused.wrappedValue = true }
            }
            if let problem = model.signInProblem {
                Callout(.error, message: problem.message, systemImage: Self.systemImage(for: problem))
                    .padding(.top, 2)
                    .id(Self.problemID)
            }
        }
    }

    private static func systemImage(for problem: APIError) -> String? {
        switch problem {
        case .rateLimited: "clock"
        case .unreachable: "wifi.exclamationmark"
        default: nil
        }
    }
}
