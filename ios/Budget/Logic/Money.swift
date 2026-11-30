import Foundation

extension Decimal {
    var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }

    /// Converts a bank amount to an exact 2-decimal Decimal (avoids binary floating-point artifacts).
    static func money(_ value: Double) -> Decimal {
        Decimal(string: String(format: "%.2f", value), locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(value)
    }

    var magnitudeValue: Decimal { self < 0 ? -self : self }

    func currency(_ code: String) -> String {
        formatted(.currency(code: code))
    }

    /// "$1.2K" style for tight spaces like chart axes.
    func compactCurrency(_ code: String) -> String {
        let value = doubleValue
        if abs(value) < 1000 { return formatted(.currency(code: code).precision(.fractionLength(0))) }
        let symbol = CurrencyInfo.symbol(for: code)
        let (scaled, suffix) = abs(value) >= 1_000_000 ? (value / 1_000_000, "M") : (value / 1000, "K")
        return symbol + scaled.formatted(.number.precision(.fractionLength(0...1))) + suffix
    }
}

enum CurrencyInfo {
    static func symbol(for code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        return formatter.currencySymbol ?? code
    }

    static let common = ["USD", "EUR", "GBP", "CAD", "AUD", "NZD", "JPY", "CHF", "SEK", "NOK", "DKK",
                         "SGD", "HKD", "INR", "MXN", "BRL", "ZAR", "PHP", "AED", "KRW", "CNY"]
}
