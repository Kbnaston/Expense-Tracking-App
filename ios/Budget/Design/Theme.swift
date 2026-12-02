import SwiftUI
import UIKit

/// Clean, minimal look: warm off-white canvas, white hairline cards, one accent colour.
/// Every color adapts to light and dark mode.
enum Theme {
    static let cardRadius: CGFloat = 16

    /// The accent the user picked in Settings (Pebble gold by default). Reading it inside a view's body
    /// makes that view follow changes, because it reads the observable AppSettings.
    @MainActor static var accent: Color { AppSettings.shared.accentTheme.color }
    @MainActor static var accentSoft: Color { AppSettings.shared.accentTheme.softColor }

    /// A rich panel in the theme colour, for the top of Home.
    @MainActor static var heroBackground: some View { heroBackground(accent) }

    /// A rich panel in any colour, e.g. an account's own colour.
    static func heroBackground(_ color: Color) -> some View {
        ZStack {
            color
            // Deepen toward the bottom-right and add two soft circles, so the panel has some depth.
            LinearGradient(colors: [.white.opacity(0.12), .black.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { proxy in
                Circle().fill(.white.opacity(0.10))
                    .frame(width: proxy.size.width * 0.7)
                    .offset(x: proxy.size.width * 0.55, y: -proxy.size.width * 0.35)
                Circle().fill(.white.opacity(0.06))
                    .frame(width: proxy.size.width * 0.5)
                    .offset(x: proxy.size.width * 0.72, y: proxy.size.height * 0.45)
            }
        }
    }

    static let positive = Color(light: 0x3B6D11, dark: 0x97C459)
    static let warning = Color(light: 0xC4511A, dark: 0xF07A3A)
    static let warningSoft = Color(light: 0xFBE9DE, dark: 0x3A1F12)
    /// A deep red so "over budget" never looks like normal progress.
    static let negative = Color(light: 0xA32D2D, dark: 0xF09595)

    static let background = Color(light: 0xFAFAF8, dark: 0x0F0F0E)
    static let card = Color(light: 0xFFFFFF, dark: 0x1B1B1A)
    static let hairline = Color(light: 0xE8E6DF, dark: 0x2C2C2A)
    static let subtleFill = Color(light: 0xF1EFE8, dark: 0x262624)

    /// The accent while under the warning threshold, amber approaching the limit, red over it.
    @MainActor static func budgetColor(progress: Double, warningAt threshold: Double = 0.8) -> Color {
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
    /// Optional colour: a soft wash from the top and a coloured border.
    var tint: Color? = nil
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(Theme.card)
                    if let tint {
                        shape.fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.08)],
                                                  startPoint: .top, endPoint: .bottom))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(tint.map { $0.opacity(0.5) } ?? Theme.hairline, lineWidth: tint == nil ? 0.5 : 1)
            }
    }
}

/// The main card at the top of a page: the same tinted style as the other cards,
/// with a slightly stronger wash and border so it stands out.
struct HeroPanelModifier: ViewModifier {
    let color: Color
    var padding: CGFloat = 20
    var shadow = true
    /// 1 is the usual strength; higher makes the colour bolder (used on Home).
    var strength: Double = 1
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(Theme.card)
                    shape.fill(LinearGradient(colors: [color.opacity(0.30 * strength), color.opacity(0.12 * strength)], startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay { shape.strokeBorder(color.opacity(min(0.6 * strength, 1)), lineWidth: strength > 1 ? 1.5 : 1) }
    }
}

/// A light, airy panel for Home's top card: a see-through wash of the colour that fades
/// across the card, a soft glow in the top corner, a fine border and a gentle coloured shadow.
struct GlowPanelModifier: ViewModifier {
    let color: Color
    var padding: CGFloat = 20
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius + 6, style: .continuous)
        let dark = scheme == .dark
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(Theme.card)
                    shape.fill(LinearGradient(colors: [color.opacity(dark ? 0.26 : 0.17), color.opacity(dark ? 0.06 : 0.03)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.fill(RadialGradient(colors: [color.opacity(dark ? 0.30 : 0.22), .clear],
                                              center: .topTrailing, startRadius: 0, endRadius: 240))
                }
            }
            .overlay { shape.strokeBorder(color.opacity(dark ? 0.45 : 0.28), lineWidth: 1) }
            .shadow(color: color.opacity(dark ? 0 : 0.16), radius: 18, y: 8)
    }
}

extension View {
    func glowPanel(_ color: Color, padding: CGFloat = 20) -> some View {
        modifier(GlowPanelModifier(color: color, padding: padding))
    }

    func card(padding: CGFloat = 16, tint: Color? = nil) -> some View { modifier(CardModifier(padding: padding, tint: tint)) }
    func heroPanel(_ color: Color, padding: CGFloat = 20, shadow: Bool = true, strength: Double = 1) -> some View {
        modifier(HeroPanelModifier(color: color, padding: padding, shadow: shadow, strength: strength))
    }

    /// Warm canvas behind lists and forms instead of the system grey.
    func themedListBackground() -> some View {
        scrollContentBackground(.hidden).background(Theme.background)
    }
}

/// Accent colours the user can choose from. Each has a light and dark version picked so white
/// text on a filled button stays readable, plus a soft tint for icon backgrounds.
enum AccentTheme: String, CaseIterable, Identifiable {
    /// Pebble gold first: it's the default and matches the logo.
    case pebble, stone, coral, rose, plum, lavender, midnight, ocean, sky, teal, mint, sage

    var id: String { rawValue }

    var name: String {
        switch self {
        case .pebble: "Pebble"
        case .stone: "Stone"
        case .coral: "Coral"
        case .rose: "Rose"
        case .plum: "Plum"
        case .lavender: "Lavender"
        case .midnight: "Midnight"
        case .ocean: "Ocean"
        case .sky: "Sky"
        case .teal: "Teal"
        case .mint: "Mint"
        case .sage: "Sage"
        }
    }

    private var values: (light: UInt32, dark: UInt32, softLight: UInt32, softDark: UInt32) {
        switch self {
        // The gold of the logo's coin slot, deepened so white text on buttons stays readable.
        case .pebble: (0xB07A2A, 0xC9913F, 0xF7EEDD, 0x2E2516)
        // The charcoal of the pebble itself.
        case .stone: (0x5B5852, 0x8E8A82, 0xF0EEEA, 0x262522)
        case .coral: (0xD85A30, 0xE8774F, 0xFAECE7, 0x3A2219)
        case .rose: (0xC2476F, 0xDB6A93, 0xF9E6ED, 0x351A25)
        case .plum: (0x8E3B8A, 0xB05AAB, 0xF5E6F4, 0x2E1A2D)
        case .lavender: (0x6A5ACD, 0x8577E8, 0xEDEAFB, 0x221E3A)
        case .midnight: (0x2E3F75, 0x6E80C4, 0xE6E9F3, 0x1A2036)
        case .ocean: (0x2F6BD8, 0x4C86EB, 0xE7EEFB, 0x16233A)
        case .sky: (0x1D7EB5, 0x3A9AD1, 0xE3F1F9, 0x10232F)
        case .teal: (0x12808A, 0x2AA3AD, 0xE2F2F3, 0x10292B)
        case .mint: (0x17866A, 0x2BA683, 0xE1F3EE, 0x0F2620)
        case .sage: (0x3B8257, 0x4FA373, 0xE5F1E9, 0x16291D)
        }
    }

    var color: Color { Color(light: values.light, dark: values.dark) }
    /// For things that store a colour, like a new savings plan's goal.
    var hex: String { String(format: "#%06X", values.light) }
    var softColor: Color { Color(light: values.softLight, dark: values.softDark) }
}
