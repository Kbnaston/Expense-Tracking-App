import SwiftUI

/// The Pebble logo: a smooth pebble with a gold coin slot, drawn in the same
/// proportions as the app icon so it stays sharp at any size.
struct PebbleMark: View {
    var size: CGFloat = 96

    static let ink = Color(light: 0x2C2C2A, dark: 0xF3EDE2)
    static let gold = Color(hex: "#E9B872")

    var body: some View {
        ZStack(alignment: .topLeading) {
            PebbleShape().fill(Self.ink)
            Capsule()
                .fill(Self.gold)
                .frame(width: size * 26 / 70, height: size * 5 / 70)
                .offset(x: size * 20 / 70, y: size * 16 / 70)
        }
        .frame(width: size, height: size * 60 / 70)
        .accessibilityHidden(true)
    }
}

/// Pebble outline from the icon design (a 70 × 60 box).
struct PebbleShape: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - 28) / 70 * rect.width, y: rect.minY + (y - 32) / 60 * rect.height)
        }
        var path = Path()
        path.move(to: p(28, 68))
        path.addCurve(to: p(74, 34), control1: p(28, 42), control2: p(52, 30))
        path.addCurve(to: p(92, 72), control1: p(94, 38), control2: p(98, 56))
        path.addCurve(to: p(46, 90), control1: p(86, 88), control2: p(64, 94))
        path.addCurve(to: p(28, 68), control1: p(32, 87), control2: p(28, 78))
        path.closeSubpath()
        return path
    }
}

enum Brand {
    static let name = "Pebble"
    static let slogan = "Little habits, lasting wealth"
    /// The full name, as on the App Store. The Home Screen shows just `name` (it only fits
    /// about 12 characters); `slogan` is the App Store subtitle and sits under the title in the app.
    static let title = "Pebble - Expense Tracker"
}

#Preview {
    VStack(spacing: 24) {
        PebbleMark(size: 120)
        PebbleMark(size: 40)
    }
    .padding()
}
