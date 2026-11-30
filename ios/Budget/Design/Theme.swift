import SwiftUI
import UIKit

/// Clean, minimal look: warm off-white canvas, white hairline cards, one coral accent.
/// Every color adapts to light and dark mode.
enum Theme {
    static let cardRadius: CGFloat = 16

    /// Coral. Also the app's AccentColor asset, so buttons and links pick it up automatically.
    static let accent = Color(light: 0xD85A30, dark: 0xE8774F)
    static let accentSoft = Color(light: 0xFAECE7, dark: 0x3A2219)

    static let positive = Color(light: 0x3B6D11, dark: 0x97C459)
    static let warning = Color(light: 0xBA7517, dark: 0xEF9F27)
    static let warningSoft = Color(light: 0xFAEEDA, dark: 0x3A2A10)
    /// Deeper than the coral accent so "over budget" never looks like normal progress.
    static let negative = Color(light: 0xA32D2D, dark: 0xF09595)

    static let background = Color(light: 0xFAFAF8, dark: 0x0F0F0E)
    static let card = Color(light: 0xFFFFFF, dark: 0x1B1B1A)
    static let hairline = Color(light: 0xE8E6DF, dark: 0x2C2C2A)
    static let subtleFill = Color(light: 0xF1EFE8, dark: 0x262624)

    /// Coral while under the warning threshold, amber approaching the limit, red over it.
    static func budgetColor(progress: Double, warningAt threshold: Double = 0.8) -> Color {
        if progress >= 1 { return negative }
        if progress >= threshold { return warning }
        return accent
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        guard cleaned.count == 6 else {
            self.init(.sRGB, red: 0.56, green: 0.56, blue: 0.58)
            return
        }
        self.init(.sRGB,
                  red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    /// A color that switches between two RGB values for light and dark mode.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                  green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255,
                  alpha: 1)
    }
}

struct CardModifier: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            }
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View { modifier(CardModifier(padding: padding)) }

    /// Warm canvas behind lists and forms instead of the system grey.
    func themedListBackground() -> some View {
        scrollContentBackground(.hidden).background(Theme.background)
    }
}
