import SatelliteNebula
import SwiftUI

struct ServerCard: View {
    static let problemID = "server-problem"

    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool

    var body: some View {
        StepCard(step: 1, title: "Server", status: model.step == .server ? .open : model.step == .noAccounts ? .warning : .done, values: doneValues, change: model.change) {
            if model.step == .noAccounts {
                noAccounts
            } else {
                addressFields
            }
        }
    }

    private var noAccounts: some View {
        VStack(alignment: .leading, spacing: 10) {
            doneValues.first?.font(.subheadline).foregroundStyle(Color.primary)
            Callout(.warning, title: "Pawlaroid needs its first account", message: "This server has no accounts yet. Create one with the setup code from the server's log, then sign in here.", systemImage: "person")
        }
    }

    private var addressFields: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 8) {
            FormField("Address", isFocused: $isFocused, hasError: model.serverProblem != nil) {
                TextField("Address", text: $model.address, prompt: Text("pi.local:7875").foregroundStyle(Color.textMuted))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { if model.canCheck { Task { await model.checkServer() } } }
                    .accessibilityHint(model.addressHelp.text)
            } accessory: {
                if !model.address.isEmpty {
                    ClearButton(text: $model.address, isFocused: $isFocused)
                }
            }
            if let problem = model.serverProblem {
                Callout(.error, title: problem.title, message: problem.message, systemImage: problem.systemImage)
                    .padding(.top, 2)
                    .id(Self.problemID)
            } else {
                AddressHelpLine(help: model.addressHelp)
            }
        }
    }

    private var doneValues: [Text] {
        guard let checked = model.checkedServer else { return [] }
        return [Text("\(Text(checked.shownAddress).monospaced()) · Pawlaroid \(checked.info.version)")]
    }
}

private struct AddressHelpLine: View {
    let help: AppModel.AddressHelp

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if help.isLocal {
                Image(systemName: "house").accessibilityHidden(true)
            }
            sentence
        }
        .font(.footnote)
        .foregroundStyle(Color.textMuted)
        .padding(.horizontal, 4)
        .accessibilityHidden(true)
    }

    private var sentence: Text {
        guard let origin = help.origin else { return Text(help.text) }
        let unbroken = origin.replacing("//", with: "//\u{2060}")  // keeps the URL from breaking after the slashes
        return Text("\(help.lead)\(Text(unbroken).monospaced().fontWeight(.semibold).foregroundStyle(Color.textSecondary))")
    }
}
