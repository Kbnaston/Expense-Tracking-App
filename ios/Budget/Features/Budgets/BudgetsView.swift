import Charts
import SwiftData
import SwiftUI

struct BudgetsView: View {
    @State private var month = Date.now
    @State private var showAddCategory = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                MonthPicker(month: $month)
                BudgetsContent(month: month)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAddCategory = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add category")
            }
        }
        .sheet(isPresented: $showAddCategory) { CategoryEditorView(category: nil) }
    }
}

private struct BudgetsContent: View {
    let month: Date
    let interval: DateInterval
    let trendMonths: [DateInterval]

    @Environment(AppSettings.self) private var settings
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @Query private var trendEntries: [LedgerEntry]
    @State private var editing: BudgetCategory?

    init(month: Date) {
        self.month = month
        interval = MonthRange.interval(containing: month)
        trendMonths = MonthRange.trailing(6, from: month)
        let start = trendMonths.first?.start ?? interval.start
        let end = interval.end
        let expense = EntryKind.expense.rawValue
        _trendEntries = Query(filter: #Predicate<LedgerEntry> {
            $0.date >= start && $0.date < end && $0.kindRaw == expense && !$0.isExcluded
        })
    }

    private var monthEntries: [LedgerEntry] {
        trendEntries.filter { $0.date >= interval.start && $0.date < interval.end }
    }

    private var spentByCategory: [UUID?: Decimal] {
        Dictionary(grouping: monthEntries, by: { $0.category?.id })
            .mapValues { $0.reduce(Decimal.zero) { $0 + $1.amount } }
    }

    private var budgeted: [BudgetCategory] {
        categories.filter { !$0.isIncome && ($0.monthlyLimit ?? 0) > 0 }
    }

    private var unbudgeted: [BudgetCategory] {
        categories.filter { !$0.isIncome && ($0.monthlyLimit ?? 0) <= 0 }
    }

    private var totalBudget: Decimal { budgeted.compactMap(\.monthlyLimit).reduce(0, +) }
    private var totalSpent: Decimal { monthEntries.reduce(0) { $0 + $1.amount } }
    private var uncategorizedSpent: Decimal { spentByCategory[nil] ?? 0 }

    private struct MonthTotal: Identifiable {
        let start: Date
        let amount: Double
        var id: Date { start }
    }

    private var trend: [MonthTotal] {
        trendMonths.map { range in
            MonthTotal(start: range.start, amount: trendEntries
                .filter { $0.date >= range.start && $0.date < range.end }
                .reduce(Decimal.zero) { $0 + $1.amount }.doubleValue)
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            overviewCard
            trendCard
            if !budgeted.isEmpty {
                categoryCard(title: "Budgets", categories: budgeted)
            }
            if !unbudgeted.isEmpty {
                categoryCard(title: budgeted.isEmpty ? "Set your first budgets" : "No limit set", categories: unbudgeted)
            }
        }
        .sheet(item: $editing) { CategoryEditorView(category: $0) }
    }

    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading) {
                    Text("Spent").font(.subheadline).foregroundStyle(.secondary)
                    MoneyText(amount: totalSpent).font(.title.bold())
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("Budgeted").font(.subheadline).foregroundStyle(.secondary)
                    MoneyText(amount: totalBudget).font(.title3.weight(.semibold))
                }
            }
            if totalBudget > 0 {
                let progress = (totalSpent / totalBudget).doubleValue
                ProgressBar(value: progress, tint: Theme.budgetColor(progress: progress, warningAt: settings.budgetWarningThreshold), height: 10)
                if let pace = paceMessage {
                    Label(pace.text, systemImage: pace.symbol)
                        .font(.footnote)
                        .foregroundStyle(pace.color)
                }
            }
            if uncategorizedSpent > 0 {
                Text("\(settings.format(uncategorizedSpent)) is uncategorized.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .card(padding: 20, tint: Theme.accent)
    }

    /// Compares spending with how far through the month we are.
    private var paceMessage: (text: String, symbol: String, color: Color)? {
        guard Calendar.current.isDate(month, equalTo: .now, toGranularity: .month), totalBudget > 0 else { return nil }
        let elapsed = MonthRange.elapsedFraction(of: interval)
        let used = (totalSpent / totalBudget).doubleValue
        if used > 1 { return ("Over your total budget this month", "exclamationmark.octagon.fill", Theme.negative) }
        if used > elapsed + 0.1 { return ("Spending faster than planned", "hare.fill", Theme.warning) }
        return ("On track for the month", "checkmark.seal.fill", Theme.positive)
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "6-month trend")
            Chart {
                ForEach(trend) { item in
                    BarMark(x: .value("Month", item.start, unit: .month), y: .value("Spent", item.amount))
                        .foregroundStyle(Calendar.current.isDate(item.start, equalTo: month, toGranularity: .month)
                                         ? Theme.accent : Theme.accent.opacity(0.3))
                        .cornerRadius(6)
                }
                if totalBudget > 0 {
                    RuleMark(y: .value("Budget", totalBudget.doubleValue))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .foregroundStyle(.secondary)
                        .annotation(position: .top, alignment: .leading) {
                            Text("Budget").font(.caption2).foregroundStyle(.secondary)
                        }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(settings.compact(Decimal(amount)))
                        }
                    }
                }
            }
            .frame(height: 180)
            .accessibilityLabel("Spending over the last six months")
        }
        .card()
    }

    private func categoryCard(title: String, categories: [BudgetCategory]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: title)
                .padding(.bottom, 8)
            ForEach(categories) { category in
                NavigationLink {
                    CategoryDetailView(category: category, interval: interval)
                } label: {
                    BudgetRow(category: category, spent: spentByCategory[category.id] ?? 0)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Edit", systemImage: "pencil") { editing = category }
                }
                if category.id != categories.last?.id { Divider().padding(.leading, 48) }
            }
        }
        .card()
    }
}

struct BudgetRow: View {
    @Environment(AppSettings.self) private var settings
    let category: BudgetCategory
    let spent: Decimal

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(category: category)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(category.name).font(.body.weight(.medium))
                    Spacer()
                    if let limit = category.monthlyLimit, limit > 0 {
                        Text("\(settings.format(spent)) / \(settings.format(limit))")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        MoneyText(amount: spent).font(.subheadline)
                    }
                }
                if let limit = category.monthlyLimit, limit > 0 {
                    let progress = (spent / limit).doubleValue
                    // The bar wears the category's own colour; only going over turns it red.
                    // Getting close is shown by the amber "left" text below.
                    ProgressBar(value: progress, tint: progress >= 1 ? Theme.negative : Color(hex: category.colorHex))
                    let left = limit - spent
                    Text(left >= 0 ? "\(settings.format(left)) left" : "\(settings.format(-left)) over budget")
                        .font(.caption)
                        .foregroundStyle(left < 0 ? Theme.negative
                                         : progress >= settings.budgetWarningThreshold ? Theme.warning : Color.secondary)
                }
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct CategoryDetailView: View {
    let category: BudgetCategory
    @State private var month: Date
    @State private var showEditor = false
    @State private var editingEntry: LedgerEntry?

    init(category: BudgetCategory, interval: DateInterval) {
        self.category = category
        _month = State(initialValue: interval.start)
    }

    private var interval: DateInterval { MonthRange.interval(containing: month) }

    private var entries: [LedgerEntry] {
        category.entries
            .filter { $0.date >= interval.start && $0.date < interval.end }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        List {
            Section {
                MonthPicker(month: $month)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                BudgetRow(category: category, spent: category.spent(in: interval))
            }
            Section(interval.start.formatted(.dateTime.month(.wide).year())) {
                if entries.isEmpty {
                    Text("No transactions in this category this month.").foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    Button { editingEntry = entry } label: { TransactionRow(entry: entry) }
                        .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(category.name)
        .toolbar {
            Button("Edit") { showEditor = true }
        }
        .sheet(isPresented: $showEditor) { CategoryEditorView(category: category) }
        .sheet(item: $editingEntry) { TransactionEditorView(entry: $0) }
    }
}
