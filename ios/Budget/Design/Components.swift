import SwiftUI

/// Formats money in the user's currency and respects "Hide amounts".
struct MoneyText: View {
    @Environment(AppSettings.self) private var settings
    let amount: Decimal
    var kind: EntryKind? = nil

    var body: some View {
        // Only income gets a color; everything else inherits the surrounding style.
        Group {
            if kind == .income {
                Text(text).foregroundStyle(Theme.positive)
            } else {
                Text(text)
            }
        }
        .monospacedDigit()
        .contentTransition(.numericText())
    }

    private var text: String {
        let formatted = settings.format(amount)
        guard !settings.hideAmounts else { return formatted }
        switch kind {
        case .income: return "+" + formatted
        case .expense: return "−" + formatted
        default: return formatted
        }
    }
}

/// Soft tinted circle with the category's color on its glyph. `filled` is the selected state.
struct CategoryIcon: View {
    let symbol: String
    let colorHex: String
    var size: CGFloat = 36
    var filled = false

    var body: some View {
        let color = Color(hex: colorHex)
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(filled ? Color.white : color)
            .frame(width: size, height: size)
            .background(filled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(color.opacity(0.14)), in: Circle())
            .accessibilityHidden(true)
    }
}

extension CategoryIcon {
    init(category: BudgetCategory?, size: CGFloat = 36, filled: Bool = false) {
        self.init(symbol: category?.symbol ?? "questionmark", colorHex: category?.colorHex ?? "#8E8E93", size: size, filled: filled)
    }
}

struct ProgressBar: View {
    let value: Double
    var tint: Color = Theme.accent
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                // On a coloured panel (white bar) the track is see-through white.
                Capsule().fill(tint == .white ? Color.white.opacity(0.25) : Theme.subtleFill)
                Capsule()
                    .fill(tint)
                    .frame(width: max(proxy.size.width * min(max(value, 0), 1), value > 0 ? height : 0))
            }
        }
        .frame(height: height)
        .animation(.spring(duration: 0.5), value: value)
        .accessibilityElement()
        .accessibilityValue(Text("\(Int((value * 100).rounded())) percent"))
    }
}

struct ProgressRing: View {
    let progress: Double
    var color: Color = Theme.accent
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(Theme.subtleFill, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.spring(duration: 0.6), value: progress)
    }
}

struct MonthPicker: View {
    @Binding var month: Date
    /// The latest month you can move to (this month by default).
    var latest: Date = .now
    /// The earliest month you can move to, if there's a limit.
    var earliest: Date? = nil

    var body: some View {
        HStack(spacing: 14) {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                .disabled(isEarliest)
                .accessibilityLabel("Previous month")
            Text(month.formatted(isCurrentYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year()))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .contentTransition(.numericText())
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
                .disabled(isCurrentMonth)
                .accessibilityLabel("Next month")
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
        .buttonStyle(.borderless)
    }

    private var isCurrentYear: Bool { Calendar.current.isDate(month, equalTo: .now, toGranularity: .year) }

    private var isCurrentMonth: Bool { month >= MonthRange.interval(containing: latest).start }
    private var isEarliest: Bool { earliest.map { month < MonthRange.interval(containing: $0).end } ?? false }

    private func shift(_ months: Int) {
        withAnimation(.snappy) {
            month = Calendar.current.date(byAdding: .month, value: months, to: month) ?? month
        }
    }
}

/// Currency entry that avoids locale parsing surprises: plain decimal keypad plus a symbol prefix.
struct CurrencyField: View {
    let title: String
    @Binding var value: Decimal
    let currencyCode: String

    var body: some View {
        HStack(spacing: 4) {
            Text(CurrencyInfo.symbol(for: currencyCode)).foregroundStyle(.secondary)
            // Empty rather than "0" when there's no amount, so the hint shows and typing doesn't start after a 0.
            TextField(title, value: Binding<Decimal?>(get: { value == 0 ? nil : value }, set: { value = $0 ?? 0 }),
                      format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
        }
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // A short bar in the theme colour marks each section.
            Capsule().fill(Theme.accent).frame(width: 4, height: 16).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            Text(title).font(.headline)
            Spacer()
            trailing.font(.subheadline)
        }
        .padding(.horizontal, 4)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

struct SymbolPicker: View {
    let symbols: [String]
    @Binding var selection: String
    let colorHex: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)], spacing: 10) {
            ForEach(symbols, id: \.self) { symbol in
                Button { selection = symbol } label: {
                    CategoryIcon(symbol: symbol, colorHex: selection == symbol ? colorHex : "#AEAEB2", size: 40)
                        .overlay {
                            if selection == symbol {
                                RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Color.primary, lineWidth: 2).padding(-3)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(symbol.replacingOccurrences(of: ".", with: " "))
            }
        }
        .padding(.vertical, 6)
    }
}

struct ColorPalettePicker: View {
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 10)], spacing: 10) {
            ForEach(DefaultData.palette, id: \.self) { hex in
                Button { selection = hex } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 32, height: 32)
                        .overlay { if selection == hex { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(hex)")
            }
        }
        .padding(.vertical, 6)
    }
}

struct ErrorBanner: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(Theme.negative)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The user's initial in a circle, or a person icon if they haven't given a name.
struct ProfileBadge: View {
    var size: CGFloat = 34
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if let initial = settings.userName.trimmingCharacters(in: .whitespaces).first {
            Text(String(initial).uppercased())
                .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Theme.accent, in: Circle())
        } else {
            Image(systemName: "person.crop.circle")
                .font(.system(size: size * 0.8))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}
