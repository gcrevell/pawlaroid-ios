import SatelliteNebula
import SwiftUI

struct AccountCard: View {
    static let problemID = "sign-in-problem"
    static let codeProblemID = "pairing-code-problem"

    @Environment(AppModel.self) private var model
    var usernameFocused: FocusState<Bool>.Binding
    var passwordFocused: FocusState<Bool>.Binding
    var deviceNameFocused: FocusState<Bool>.Binding
    var codeFocused: FocusState<Bool>.Binding

    var body: some View {
        let isOpen = model.step == .account
        StepCard(step: 2, title: "Account", aside: isOpen ? nil : "Password or QR code", status: isOpen ? .open : .dimmed) {
            content
        }
    }

    private var content: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 12) {
            SegmentedPicker(signInMethod: $model.signInMethod).disabled(model.isSigningIn)
            switch model.signInMethod {
            case .password: fields
            case .qrCode: qrCode
            }
        }
    }

    @ViewBuilder private var qrCode: some View {
        if model.isTypingCode {
            codeField
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if let photo = model.unreadablePhoto { noCode(photo) } else { howTo }
                Button {
                    model.typeCode()
                } label: {
                    Label("Type the code instead", systemImage: "keyboard")
                }
                .buttonStyle(.grayCapsule)
            }
        }
    }

    @ViewBuilder private var howTo: some View {
        CameraAppPicture()
        Text("Open the Camera app and point it at the QR code on Pawlaroid's Devices page, then tap Open in Pawlaroid.")
            .font(.subheadline)
            .padding(.horizontal, 4)
        VStack(spacing: 6) {
            QRPhotoPicker(title: "Choose a photo of the QR code")
            Text("A screenshot of it works too.").font(.footnote).foregroundStyle(Color.textMuted)
        }
        .padding(.top, 2)
    }

    @ViewBuilder private func noCode(_ photo: Data) -> some View {
        Callout(
            .error, title: "No pairing code in this photo",
            message: "Choose a photo or screenshot that shows the whole QR code, or type the code instead.", photo: photo
        )
        .id(model.unreadablePhotoCount)
        QRPhotoPicker(title: "Choose another photo")
    }

    private var codeField: some View {
        @Bindable var model = model
        let help = "The code is under the QR code on the Devices page. It works once, for 3 minutes."
        let problem = model.pairingCodeProblem
        return VStack(alignment: .leading, spacing: 8) {
            FormField("Pairing code", isFocused: codeFocused, hasError: problem != nil) {
                TextField("", text: $model.pairingCode)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .speechSpellsOutCharacters()
                    .submitLabel(.go)
                    .onSubmit { Task { await model.pair() } }
                    .accessibilityHint(help)
            }
            Label {
                Text(problem ?? help)
            } icon: {
                Image(systemName: problem == nil ? "info.circle" : "exclamationmark.circle")
            }
            .font(.footnote)
            .foregroundStyle(problem == nil ? Color.textMuted : Color.stateError)
            .padding(.horizontal, 4)
            .accessibilityHidden(problem == nil)
            .id(Self.codeProblemID)
            .task(id: model.pairingCodeProblemCount) {
                if let problem { AccessibilityNotification.Announcement(problem).post() }
            }
            SignInProblemCallout()
        }
        .task { codeFocused.wrappedValue = true }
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
            SignInProblemCallout()
        }
    }
}

struct SignInProblemCallout: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let problem = model.signInProblem {
            Callout(.error, message: problem.message, systemImage: Self.systemImage(for: problem))
                .padding(.top, 2)
                .id(AccountCard.problemID)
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

extension SegmentedPicker where Value == AppModel.SignInMethod {
    init(signInMethod selection: Binding<AppModel.SignInMethod>) {
        self.init("Sign in with", selection: selection, segments: [
            .init("Password", systemImage: "key", value: .password), .init("QR code", systemImage: "qrcode", value: .qrCode),
        ])
    }
}
