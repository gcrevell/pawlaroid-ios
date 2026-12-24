import SatelliteNebula
import SwiftUI

struct ChoiceSetting: View {
    let setting: Setting
    @Environment(SettingsModel.self) private var model
    @State private var lastTapped: SettingValue?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            SettingLabel(setting: setting)
            VStack(spacing: 0) {
                ForEach(setting.options ?? [], id: \.value) { option in
                    if option != setting.options?.first {
                        Color.borderMuted.opacity(0.6).frame(height: 0.5).padding(.horizontal, 14)
                    }
                    ChoiceRow(option: option, isPicked: option == setting.pickedOption) { pick(.text(option.value)) }
                }
            }
            .background(Color.controlFill, in: .rect(cornerRadius: CornerRadius.field))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(setting.name)
            if let warning = setting.pickedOption?.warning {
                Callout(.warning, message: warning, announces: lastTapped == setting.value)
            }
        }
    }

    private func pick(_ value: SettingValue) {
        guard value != setting.value else { return }
        lastTapped = value
        model.change(setting.key, to: value)
    }
}

private struct ChoiceRow: View {
    let option: Setting.Option
    let isPicked: Bool
    let pick: () -> Void
    @Environment(SettingsModel.self) private var model

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.name).fontWeight(isPicked ? .semibold : .regular).foregroundStyle(SettingText())
                    Text(option.description).font(.subheadline).foregroundStyle(SettingText(color: .textSecondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(SettingText(color: .accentPrimary))
                    .opacity(isPicked ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(.setting)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityHint(model.lockedHint)
    }
}
