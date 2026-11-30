import SwiftUI

/// Formats money in the user's currency and respects "Hide amounts".
struct MoneyText: View {
    @Environment(AppSettings.self) private var settings
    let amount: Decimal
    var kind: EntryKind? = nil

    var body: some View {
        Text(text)
            .foregroundStyle(kind == .income ? Theme.positive : .primary)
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

struct CategoryIcon: View {
    let symbol: String
    let colorHex: String
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(hex: colorHex).gradient, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension CategoryIcon {
    init(category: BudgetCategory?, size: CGFloat = 36) {
        self.init(symbol: category?.symbol ?? "questionmark", colorHex: category?.colorHex ?? "#8E8E93", size: size)
    }
}

struct ProgressBar: View {
    let value: Double
    var tint: Color = .accentColor
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                Capsule()
                    .fill(tint.gradient)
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
    var color: Color = .accentColor
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.spring(duration: 0.6), value: progress)
    }
}

struct MonthPicker: View {
    @Binding var month: Date

    var body: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous month")
            Spacer()
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(.headline)
                .contentTransition(.numericText())
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
                .disabled(isCurrentMonth)
                .accessibilityLabel("Next month")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 4)
    }

    private var isCurrentMonth: Bool { Calendar.current.isDate(month, equalTo: .now, toGranularity: .month) }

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
            TextField(title, value: $value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
        }
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.bold())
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
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
