import SatelliteNebula
import SwiftUI

/// One of Setup's numbered cards. It shows its `content` only while open, reached or warning, and
/// Change only when given a `change` action. A warning card is drawn like an open one, with Change
/// where the aside goes. A reached card is drawn like an open one with the plain accent badge, for a
/// step filled in along with the current one. Put `.stepCardAnimation(value:)` on the stack holding
/// the cards, so the ones below a card that collapses move with it.
struct StepCard<Content: View>: View {
    enum Status {
        case dimmed, open, reached, warning, done
    }

    let step: Int
    var stepCount = 3
    let title: String
    var aside: String?
    let status: Status
    var values: [Text] = []
    var change: (() -> Void)?
    var doneImage: String?
    @ViewBuilder let content: Content

    @ScaledMetric private var badgeSize = 28.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if status == .done { summary } else { header }
            if status == .open || status == .reached || status == .warning { content }
        }
        .padding(insets)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surfacePanel, in: .rect(cornerRadius: 26))
        .disabled(status == .dimmed)
    }

    private var insets: EdgeInsets {
        switch status {
        case .dimmed: .init(top: 15, leading: 16, bottom: 15, trailing: 16)
        case .open, .reached, .warning: .init(top: 12, leading: 16, bottom: 16, trailing: 16)
        case .done: .init(top: 11, leading: 16, bottom: 12, trailing: 16)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            badge
            ViewThatFits(in: .horizontal) {
                HStack { heading(.headline); Spacer(minLength: 8); trailing }
                VStack(alignment: .leading) { heading(.headline); trailing }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            badge
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack { heading(.footnote.weight(.semibold)); Spacer(minLength: 8); changeButton }
                    VStack(alignment: .leading, spacing: 0) { heading(.footnote.weight(.semibold)); changeButton }
                }
                ForEach(values.indices, id: \.self) { index in
                    values[index].font(.subheadline).foregroundStyle(index == 0 ? Color.primary : Color.textSecondary)
                }
            }
        }
    }

    @ViewBuilder private var changeButton: some View {
        if let change {
            Button("Change", action: change).fixedSize().frame(minHeight: 44).padding(.vertical, -12)
                .accessibilityLabel("Change \(title)")
        }
    }

    private var headingColor: Color {
        switch status {
        case .dimmed: .textSecondary
        case .open, .reached, .warning: .primary
        case .done: .textMuted
        }
    }

    private func heading(_ font: Font) -> some View {
        Text(title)
            .font(font)
            .foregroundStyle(headingColor)
            .accessibilityLabel("Step \(step) of \(stepCount), \(title)\(status == .done ? ", Done" : status == .warning ? ", Needs attention" : "")")
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var trailing: some View {
        if status == .warning {
            changeButton
        } else if let aside {
            Text(aside).font(.subheadline).foregroundStyle(Color.textMuted)
        }
    }

    private var badge: some View {
        Group {
            switch status {
            case .done: Image(systemName: doneImage ?? "checkmark")
            case .warning: Image(systemName: "exclamationmark.triangle")
            default: Text("\(step)").monospacedDigit()
            }
        }
        .font(.subheadline.bold())
        .foregroundStyle(badgeColors.foreground)
        .frame(width: badgeSize, height: badgeSize)
        .background(badgeColors.background, in: .circle)
        .accessibilityHidden(true)
    }

    private var badgeColors: (foreground: Color, background: Color) {
        switch status {
        case .dimmed: (.textMuted, .primary.opacity(0.08))
        case .open: (.textOnAccent, .accentPrimaryDeep)
        case .reached: (.accentColor, .accentColor.opacity(0.1))
        case .warning: (.stateWarning, .stateWarning.opacity(0.15))
        case .done where doneImage != nil: (.accentColor, .accentColor.opacity(0.1))
        case .done: (.stateSuccess, .stateSuccess.opacity(0.15))
        }
    }
}

private struct StepCardAnimation: ViewModifier {
    let value: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .smooth, value: value)
    }
}

extension View {
    func stepCardAnimation(value: Int) -> some View {
        modifier(StepCardAnimation(value: value))
    }
}

private let address = Text("\(Text("192.168.1.20:7875").monospaced()) · Pawlaroid 2026.11.3")

#Preview("Each state") {
    VStack(spacing: 12) {
        StepCard(step: 1, title: "Server", status: .done, values: [address], change: {}) {}
        StepCard(step: 1, title: "Server", status: .warning, values: [address], change: {}) {
            Callout(.warning, title: "Pawlaroid needs its first account", message: "Use the setup code from the server's log.")
        }
        StepCard(step: 2, title: "Account", status: .open) {
            Text("Username").foregroundStyle(Color.textSecondary).padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.08), in: .rect(cornerRadius: 14))
        }
        StepCard(step: 3, title: "This iPhone", status: .reached) {
            Text("How this iPhone appears on the Devices page.").font(.footnote).foregroundStyle(Color.textMuted)
        }
        StepCard(step: 3, title: "This iPhone", aside: "Its name", status: .dimmed) {}
    }
    .padding(16)
    .background(Color.surfacePage)
}

#Preview("Moving through the steps") {
    @Previewable @State var current = 1
    let titles = ["Server", "Account", "This iPhone"]
    VStack(spacing: 12) {
        ForEach(titles.indices, id: \.self) { index in
            let step = index + 1
            StepCard(
                step: step, title: titles[index], aside: "Its name",
                status: step < current ? .done : step == current ? .open : .dimmed,
                values: [address], change: { current = step }
            ) {
                Button("Next step") { current += 1 }.padding(.vertical, 8)
            }
        }
    }
    .stepCardAnimation(value: current)
    .padding(16)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Color.surfacePage)
}
