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
}
