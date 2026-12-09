import SwiftUI

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    static let stateError = Color(light: 0xC62839, dark: 0xFF525A)
    static let stateWarning = Color(light: 0x8F4F00, dark: 0xFCB100)
    static let textSecondary = Color(light: 0x4A4759, dark: 0xBAB8CC)
    static let stateSuccess = Color(light: 0x1B7A36, dark: 0x00DD8B)
    static let surfacePage = Color(light: 0xF2F2F4, dark: 0x1C1C1F)
    static let surfacePanel = Color(light: 0xFFFFFF, dark: 0x252529)
    static let accentDeep = Color(light: 0x7209B7, dark: 0x7209B7)
    static let textOnAccent = Color(light: 0xEEEDF9, dark: 0xEEEDF9)
    static let focusedLabel = Color(light: 0x7209B7, dark: 0xBAB8CC)
    static let syntaxCyan = Color(light: 0x00709C, dark: 0x00DDF4)
    static let syntaxTeal = Color(light: 0x00756D, dark: 0x06BBA1)
    static let textMuted = Color(light: 0x6B6880, dark: 0x8E87B0)
    static let borderDefault = Color(light: 0xD9D8DF, dark: 0x3A3A41)
}
