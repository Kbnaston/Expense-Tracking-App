import Charts
import SwiftData
import SwiftUI

private let uncategorizedHex = "#8E8E93"

private extension CategorySpend {
    var color: Color { Color(hex: category?.colorHex ?? uncategorizedHex) }
    var name: String { category?.name ?? "Uncategorized" }
}

/// Pie (donut) chart of spending by category. The middle shows the total, or the
/// selected category when a slice is highlighted.
struct SpendingPieChart: View {
    let items: [CategorySpend]
    var selectedID: String? = nil
    var lineWidthRatio: CGFloat = 0.6
    @Environment(AppSettings.self) private var settings

    private var total: Decimal { items.reduce(0) { $0 + $1.amount } }
    private var selected: CategorySpend? { items.first { $0.id == selectedID } }

    var body: some View {
        Chart(items) { item in
            SectorMark(angle: .value("Spent", item.amount.doubleValue),
                       innerRadius: .ratio(lineWidthRatio),
                       angularInset: 1.5)
                .cornerRadius(4)
                .foregroundStyle(item.color)
                .opacity(selectedID == nil || selectedID == item.id ? 1 : 0.3)
        }
        .chartLegend(.hidden)
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame {
                    let rect = geometry[frame]
                    VStack(spacing: 2) {
                        Text(selected?.name ?? "Spent")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(settings.compact(selected?.amount ?? total))
                            .font(.system(.headline, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        if let selected, total > 0 {
                            Text(Self.percent(selected.amount, of: total))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: rect.width * lineWidthRatio * 0.85)
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Spending by category")
        .accessibilityValue(items.prefix(5).map { "\($0.name) \(Self.percent($0.amount, of: total))" }.joined(separator: ", "))
    }

    static func percent(_ part: Decimal, of whole: Decimal) -> String {
        guard whole > 0 else { return "0%" }
        let value = (part / whole).doubleValue
        return value < 0.01 && value > 0 ? "<1%" : "\(Int((value * 100).rounded()))%"
    }
}

/// Home card: this month's spending by category, with the top five listed.
struct SpendingCard: View {
    let entries: [LedgerEntry]
    let month: Date
    @Environment(AppSettings.self) private var settings

    private var items: [CategorySpend] { CategorySpend.group(entries) }
    private var total: Decimal { items.reduce(0) { $0 + $1.amount } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Spending by category") {
                NavigationLink("See all") { SpendingBreakdownView(month: month) }
            }
            NavigationLink { SpendingBreakdownView(month: month) } label: {
                Group {
                    if items.isEmpty {
                        HStack(spacing: 12) {
                            Image(systemName: "chart.pie").font(.title2).foregroundStyle(Theme.accent)
                            Text("Your spending by category will show here once you add expenses this month.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(alignment: .center, spacing: 18) {
                            SpendingPieChart(items: items)
                                .frame(width: 136, height: 136)
                            VStack(alignment: .leading, spacing: 9) {
                                ForEach(items.prefix(5)) { item in
                                    HStack(spacing: 8) {
                                        Circle().fill(item.color).frame(width: 8, height: 8)
                                        Text(item.name).lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text(SpendingPieChart.percent(item.amount, of: total))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                    .font(.footnote)
                                }
                                if items.count > 5 {
                                    Text("+\(items.count - 5) more").font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
                .card(padding: 16)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Full breakdown for a month: an interactive pie chart and every category with its share.
struct SpendingBreakdownView: View {
    @State var month: Date

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                MonthPicker(month: $month)
                    .frame(maxWidth: .infinity)
                BreakdownContent(interval: MonthRange.interval(containing: month))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(Theme.background)
        .navigationTitle("Spending")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct BreakdownContent: View {
    let interval: DateInterval
    @Query private var entries: [LedgerEntry]
    @Environment(AppSettings.self) private var settings
    @State private var selectedID: String?

    init(interval: DateInterval) {
        self.interval = interval
        let start = interval.start
        let end = interval.end
        _entries = Query(filter: #Predicate<LedgerEntry> { $0.date >= start && $0.date < end })
    }

    private var items: [CategorySpend] { CategorySpend.group(entries) }
    private var total: Decimal { items.reduce(0) { $0 + $1.amount } }

    var body: some View {
        if items.isEmpty {
            ContentUnavailableView("No spending this month", systemImage: "chart.pie",
                                   description: Text("Expenses you add or import for this month will be broken down here."))
                .padding(.top, 40)
        } else {
            VStack(spacing: 16) {
                VStack(spacing: 12) {
                    SpendingPieChart(items: items, selectedID: selectedID, lineWidthRatio: 0.62)
                        .chartOverlay { proxy in
                            GeometryReader { geometry in
                                Rectangle().fill(.clear).contentShape(Rectangle())
                                    .onTapGesture { location in
                                        guard let frame = proxy.plotFrame else { return }
                                        let tapped = item(at: location, in: geometry[frame])?.id
                                        withAnimation(.snappy) { selectedID = tapped == selectedID ? nil : tapped }
                                    }
                            }
                        }
                        .frame(height: 260)
                    Text(selectedID == nil ? "Tap a slice or a category to highlight it." : "Tap again to show everything.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .card(padding: 20)

                VStack(spacing: 0) {
                    ForEach(items) { item in
                        row(item)
                        if item.id != items.last?.id { Divider().padding(.leading, 48) }
                    }
                }
                .card(padding: 12)
            }
        }
    }

    private func row(_ item: CategorySpend) -> some View {
        let share = total > 0 ? (item.amount / total).doubleValue : 0
        let content = HStack(spacing: 12) {
            if let category = item.category {
                CategoryIcon(category: category)
            } else {
                CategoryIcon(symbol: "questionmark", colorHex: uncategorizedHex)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(item.name).font(.body)
                    Spacer()
                    MoneyText(amount: item.amount).font(.body.weight(.medium))
                }
                HStack(spacing: 8) {
                    ProgressBar(value: share, tint: item.color, height: 4)
                    Text(SpendingPieChart.percent(item.amount, of: total))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .opacity(selectedID == nil || selectedID == item.id ? 1 : 0.45)

        return Group {
            if let category = item.category {
                NavigationLink { CategoryDetailView(category: category, interval: interval) } label: { content }
                    .buttonStyle(.plain)
            } else {
                content.onTapGesture { withAnimation(.snappy) { selectedID = selectedID == item.id ? nil : item.id } }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Finds the slice under a tap. Slices start at 12 o'clock and run clockwise;
    /// a tap in the hole or outside the ring selects nothing.
    private func item(at point: CGPoint, in plot: CGRect) -> CategorySpend? {
        let dx = point.x - plot.midX
        let dy = point.y - plot.midY
        let radius = min(plot.width, plot.height) / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance <= radius, distance >= radius * 0.62 else { return nil }
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        let target = angle / (2 * .pi) * total.doubleValue
        var running = 0.0
        for item in items {
            running += item.amount.doubleValue
            if target <= running { return item }
        }
        return items.last
    }
}
