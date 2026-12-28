import SatelliteNebula
import SwiftUI

struct SettingView: View {
    let setting: Setting
    @Environment(SettingsModel.self) private var model
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var isEditingPath = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            control
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .disabled(model.isLocked(setting))
                .accessibilityHint(model.lockedHint)
                .overlayPreferenceValue(InfoPlace.self) { place in
                    if let place, let info = setting.info {
                        GeometryReader { row in
                            let x = row[place].midX
                            InfoButton(name: setting.name, info: info)
                                .position(x: layoutDirection == .rightToLeft ? row.size.width - x : x, y: row[place].midY)
                                .accessibilitySortPriority(-1)
                        }
                    }
                }
            if !isEditingPath, let problem = model.saveProblems[setting.key] {
                Callout(.error, title: "Couldn't save \(setting.name)", message: problem.isLostServer ? "Once the server answers, check it and try again." : problem.message)
            }
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var control: some View {
        switch setting.type {
        case .boolean: SwitchSetting(setting: setting)
        case .dropdown: ChoiceSetting(setting: setting)
        case .number: NumberSetting(setting: setting)
        case .photoPath: PhotoPathSetting(setting: setting, isEditing: $isEditingPath)
        }
    }
}

/// Unlike `.plain`, it doesn't dim a disabled button, whose text is `SettingText`.
struct SettingButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension ButtonStyle where Self == SettingButtonStyle {
    static var setting: Self { .init() }
}

/// Muted while the setting is locked. Fading the text instead would leave it hard to read.
struct SettingText: ShapeStyle {
    var color = Color.primary

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.isEnabled ? color : .textMuted
    }
}

struct SettingLabel: View {
    let setting: Setting
    @Environment(SettingsModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Text(setting.name).foregroundStyle(SettingText())
                if setting.info != nil {
                    InfoButton.symbol.hidden().anchorPreference(key: InfoPlace.self, value: .bounds) { $0 }
                }
            }
            if let description = model.reasonOff(for: setting) ?? setting.description, setting.type != .photoPath {
                Text(description).font(.subheadline).foregroundStyle(SettingText(color: .textSecondary))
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
