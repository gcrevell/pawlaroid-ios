import SatelliteNebula
import SwiftUI

struct PairingDetailsCards: View {
    @Environment(AppModel.self) private var model
    let link: PairLink

    var body: some View {
        let origin = Text(link.server.origin).monospaced()
        StepCard(
            step: 1, title: "Server, from the QR code", status: model.serverProblem == nil ? .done : .warning,
            values: [origin], doneImage: "qrcode") {
            if let problem = model.serverProblem {
                VStack(alignment: .leading, spacing: 10) {
                    origin.font(.subheadline)
                    Callout(.error, title: problem.title, message: problem.message, systemImage: problem.systemImage)
                        .id(ServerCard.problemID)
                }
            }
        }
        StepCard(step: 2, title: "Account", status: .reached) {
            VStack(alignment: .leading, spacing: 12) {
                SignInMethodPicker(selection: .constant(.qrCode)).disabled(true)
                VStack(alignment: .leading, spacing: 8) {
                    CodeField(code: link.code)
                    Text("The code works once, for 3 minutes.")
                        .font(.footnote)
                        .foregroundStyle(Color.textMuted)
                        .padding(.horizontal, 4)
                        .accessibilityHidden(true)
                    SignInProblemCallout()
                }
            }
        }
    }
}

private struct CodeField: View {
    let code: PairingCode

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { text; pill }
            VStack(alignment: .leading, spacing: 8) { text; pill }
        }
        .padding(.init(top: 6, leading: 14, bottom: 6, trailing: 14))
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(.primary.opacity(0.08), in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Pairing code, from the QR code")
        .accessibilityValue(Text(code.display).speechSpellsOutCharacters())
        .accessibilityHint("The code works once, for 3 minutes.")
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Pairing code").font(.footnote.weight(.medium)).foregroundStyle(Color.textSecondary)
            Text(code.display).font(.body.monospaced()).speechSpellsOutCharacters()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var pill: some View {
        Label("From the QR code", systemImage: "checkmark")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.stateSuccess)
            .padding(.horizontal, 9)
            .padding(.vertical, 1)
            .background(Color.stateSuccess.opacity(0.15), in: .capsule)
    }
}
