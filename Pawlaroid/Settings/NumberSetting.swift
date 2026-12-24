import SatelliteNebula
import SwiftUI

struct NumberSetting: View {
    let setting: Setting
    @Environment(SettingsModel.self) private var model
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isEnabled) private var isEnabled
    @State private var isTyping = false

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            SettingLabel(setting: setting).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button { isTyping = true } label: {
                    Text(setting.shownValue)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(SettingText(color: .textSecondary))
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.setting)
                .accessibilityLabel("Type \(setting.name)")
                .accessibilityValue(setting.shownValue)
                Stepper(setting.name, onIncrement: step(to: setting.numberAbove), onDecrement: step(to: setting.numberBelow))
                    .labelsHidden()
                    .accessibilityRepresentation { stepButtons }
            }
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
            .padding(.vertical, -6)
        }
        .sheet(isPresented: $isTyping) { NumberSheet(setting: setting).environment(\.isEnabled, true) }
    }

    /// The stepper's own halves don't tell VoiceOver that they're dimmed, or why.
    private var stepButtons: some View {
        HStack(spacing: 0) {
            ForEach([("Decrement", setting.numberBelow), ("Increment", setting.numberAbove)], id: \.0) { name, number in
                Button { step(to: number)?() } label: { Color.clear.frame(width: 47, height: 32) }
                    .buttonStyle(.setting)
                    .accessibilityLabel("\(setting.name), \(name)")
                    .accessibilityValue(setting.shownValue)
                    .accessibilityHint(model.lockedHint)
                    .disabled(number == nil)
            }
        }
    }

    private func step(to number: Int?) -> (() -> Void)? {
        guard isEnabled, let number else { return nil }  // a stepper dims only the halves that have no action
        return { model.changeAfterPause(setting.key, to: .number(number)) }
    }
}

private struct NumberSheet: View {
    let setting: Setting
    @Environment(SettingsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var isFocused: Bool

    // An iPad can float its number pad over the sheet, where it covers the mistake and Cancel.
    private static let keyboard: UIKeyboardType = UIDevice.current.userInterfaceIdiom == .pad ? .numbersAndPunctuation : .numberPad

    init(setting: Setting) {
        self.setting = setting
        _text = State(initialValue: setting.typedValue)
    }

    private var typed: Result<Int, NumberMistake> { setting.number(typed: text) }

    private var mistake: String? {
        if case .failure(let mistake) = typed, text != setting.typedValue { mistake.message } else { nil }
    }

    private var newNumber: Int? {
        if let number = try? typed.get(), number != setting.value.number { number } else { nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !model.isReachable {
                        LostServerCallout(message: "You can save this once this \(DeviceModel.defaultName) connects to it again.", announces: model.saveProblems.values.contains(where: \.isLostServer))
                    }
                    if let description = setting.description {
                        Text(description).font(.subheadline).foregroundStyle(Color.textSecondary).padding(.horizontal, 4)
                    }
                    FormField(setting.name, isFocused: $isFocused, hasError: mistake != nil) {
                        TextField(setting.name, text: $text).keyboardType(Self.keyboard).autocorrectionDisabled().monospacedDigit().onSubmit(save)
                    } accessory: {
                        if let unit = setting.unitName(for: (try? typed.get()) ?? 0) {
                            Text(unit).foregroundStyle(Color.textMuted).padding(.trailing, 8)
                        }
                    }
                    if let mistake {
                        Label(mistake, systemImage: "exclamationmark.circle").foregroundStyle(Color.stateError).helpLine()
                    } else if let range = setting.range {
                        Text(range).foregroundStyle(Color.textMuted).helpLine()
                    }
                }
                .padding(16)
                .readableColumn()
            }
            .scrollBounceBehavior(.basedOnSize)
            .containerBackground(Color.surfacePage, for: .navigation)
            .navigationTitle(setting.name)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", role: .confirm, action: save)
                        .tint(.accentPrimaryDeep)
                        .disabled(newNumber == nil || !model.isReachable)
                }
            }
        }
        .onAppear { isFocused = true }
        .onChange(of: mistake) {
            if let mistake { AccessibilityNotification.Announcement(mistake).post() }
        }
    }

    private func save() {
        guard let newNumber, model.isReachable else { return }
        model.change(setting.key, to: .number(newNumber))
        dismiss()
    }
}

private extension View {
    func helpLine() -> some View {
        font(.footnote).padding(.horizontal, 4)
    }
}
