import SwiftUI

struct ServerCard: View {
    @Binding var address: String
    @FocusState private var isFocused: Bool

    var body: some View {
        StepCard(step: 1, title: "Server", status: .open) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Address").font(.footnote.weight(.medium)).foregroundStyle(Color.textSecondary).accessibilityHidden(true)
                    TextField("Address", text: $address, prompt: Text("pi.local:7875").foregroundStyle(Color.textMuted))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($isFocused)
                        .accessibilityHint(help)
                }
                .padding(.init(top: 6, leading: 14, bottom: 6, trailing: 14))
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .background(.primary.opacity(0.08), in: .rect(cornerRadius: 14))
                .contentShape(.rect)
                .onTapGesture { isFocused = true }
                Text(help).font(.footnote).foregroundStyle(Color.textMuted).padding(.horizontal, 4)
                    .accessibilityHidden(true)
            }
        }
    }

    private let help = "The address you open Pupload at in a browser."
}
