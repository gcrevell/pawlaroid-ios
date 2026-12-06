import SwiftUI

struct ServerCard: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var model = model
        StepCard(step: 1, title: "Server", status: model.step == .server ? .open : .done, values: doneValues, change: model.change) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Address").font(.footnote.weight(.medium)).foregroundStyle(Color.textSecondary).accessibilityHidden(true)
                    TextField("Address", text: $model.address, prompt: Text("pi.local:7875").foregroundStyle(Color.textMuted))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { if model.canCheck { Task { await model.checkServer() } } }
                        .focused($isFocused)
                        .accessibilityHint(model.addressHelp)
                }
                .padding(.init(top: 6, leading: 14, bottom: 6, trailing: 14))
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .background(.primary.opacity(0.08), in: .rect(cornerRadius: 14))
                .contentShape(.rect)
                .onTapGesture { isFocused = true }
                Text(model.addressHelp).font(.footnote).foregroundStyle(Color.textMuted).padding(.horizontal, 4)
                    .accessibilityHidden(true)
            }
        }
    }

    private var doneValues: [Text] {
        guard let checked = model.checkedServer else { return [] }
        return [Text("\(Text(checked.shownAddress).monospaced()) · Pupload \(checked.info.version)")]
    }
}
