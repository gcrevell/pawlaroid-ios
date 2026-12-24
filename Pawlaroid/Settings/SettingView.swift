import SatelliteNebula
import SwiftUI

struct SettingView: View {
    let setting: Setting
    @Environment(SettingsModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            control.frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            if let problem = model.saveProblems[setting.key] {
                Callout(.error, title: "Couldn't save \(setting.name)", message: problem.message)
            }
        }
        .padding(.vertical, 11)
    }

    @ViewBuilder private var control: some View {
        switch setting.type {
        case .boolean: SwitchSetting(setting: setting)
        case .dropdown: ChoiceSetting(setting: setting)
        case .number: NumberSetting(setting: setting)
        case .photoPath: SettingValueRow(setting: setting)
        }
    }
}

struct SettingLabel: View {
    let setting: Setting

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(setting.name)
            if let description = setting.description, setting.type != .photoPath {
                Text(description).font(.subheadline).foregroundStyle(Color.textSecondary)
            }
        }
    }
}

private struct SwitchSetting: View {
    let setting: Setting
    @Environment(SettingsModel.self) private var model

    var body: some View {
        Toggle(isOn: Binding { setting.value.bool ?? false } set: { model.change(setting.key, to: .bool($0)) }) {
            SettingLabel(setting: setting)
        }
        .tint(.accentPrimaryDeep)
        .padding(.trailing, 2)
    }
}

private struct SettingValueRow: View {
    let setting: Setting
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isStacked = setting.type == .photoPath || dynamicTypeSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            SettingLabel(setting: setting).frame(maxWidth: .infinity, alignment: .leading)
            Text(setting.shownValue)
                .font(setting.type == .photoPath ? .subheadline.monospaced() : .body.monospacedDigit())
                .foregroundStyle(Color.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}
