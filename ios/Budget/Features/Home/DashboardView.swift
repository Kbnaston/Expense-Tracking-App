import SwiftData
import SwiftUI

struct DashboardView: View {
    @Binding var selectedTab: AppTab
    @Binding var planSection: PlanSection
    @Environment(BankSyncService.self) private var bankSync
    @Environment(\.modelContext) private var context
    @State private var month = Date.now

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if bankSync.isSyncing {
                        ProgressView("Syncing accounts…").font(.footnote).frame(maxWidth: .infinity)
                    }
                    if let error = bankSync.lastError {
                        ErrorBanner(message: error).card(padding: 12)
                    }
                    DashboardContent(month: month, selectedTab: $selectedTab, planSection: $planSection)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await bankSync.sync(context: context) }
        }
    }

    private var header: some View {
        HStack {
            MonthPicker(month: $month)
            Spacer()
            Button { selectedTab = .you } label: {
                Image(systemName: "person.crop.circle")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("You and settings")
        }
        .padding(.top, 8)
    }
}

private struct DashboardContent: View {
    let month: Date
    let interval: DateInterval
    @Binding var selectedTab: AppTab
    @Binding var planSection: PlanSection
    @Environment(AppSettings.self) private var settings
    @Query private var monthEntries: [LedgerEntry]
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @Query(sort: \Bill.nextDueDate) private var bills: [Bill]
    @Query(DashboardContent.recentDescriptor) private var recent: [LedgerEntry]

    static var recentDescriptor: FetchDescriptor<LedgerEntry> {
        var descriptor = FetchDescriptor<LedgerEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 5
        return descriptor
    }

    init(month: Date, selectedTab: Binding<AppTab>, planSection: Binding<PlanSection>) {
        self.month = month
        let interval = MonthRange.interval(containing: month)
        self.interval = interval
        _selectedTab = selectedTab
        _planSection = planSection
        let start = interval.start
        let end = interval.end
        _monthEntries = Query(filter: #Predicate<LedgerEntry> { $0.date >= start && $0.date < end },
                              sort: \LedgerEntry.date, order: .reverse)
    }

    private var isCurrentMonth: Bool { Calendar.current.isDate(month, equalTo: .now, toGranularity: .month) }
    private var spent: Decimal { monthEntries.filter(\.countsTowardBudget).reduce(0) { $0 + $1.amount } }
    private var income: Decimal { monthEntries.filter { $0.kind == .income && !$0.isExcluded }.reduce(0) { $0 + $1.amount } }
    private var budgeted: Decimal { categories.filter { !$0.isIncome }.compactMap(\.monthlyLimit).reduce(0, +) }
    private var left: Decimal { budgeted - spent }

    /// Days left in the month including today.
    private var daysLeft: Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = calendar.dateComponents([.day], from: today, to: interval.end).day ?? 0
        return max(days, 1)
    }

    /// The category closest to (or furthest over) its limit, if any is past the warning line.
    private var topAlert: (category: BudgetCategory, ratio: Double)? {
        categories.compactMap { category -> (BudgetCategory, Double)? in
            guard !category.isIncome, let limit = category.monthlyLimit, limit > 0 else { return nil }
            let ratio = (category.spent(in: interval) / limit).doubleValue
            return ratio >= settings.budgetWarningThreshold ? (category, ratio) : nil
        }
        .max { $0.1 < $1.1 }
    }

    private var upcomingBills: [Bill] {
        let horizon = Calendar.current.date(byAdding: .day, value: 14, to: .now) ?? .now
        return Array(bills.filter { $0.nextDueDate <= horizon }.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            hero
            HStack(spacing: 12) {
                StatTile(title: "Spent", amount: spent)
                StatTile(title: "Income", amount: income, kind: .income)
            }
            if let alert = topAlert { alertBanner(alert.category, ratio: alert.ratio) }
            if !upcomingBills.isEmpty { billsSection }
            recentSection
        }
    }

    // MARK: Sections

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            if budgeted > 0 {
                Text(left >= 0 ? "Left to spend" : "Over budget")
                    .font(.subheadline)
                    .foregroundStyle(left >= 0 ? Color.secondary : Theme.negative)
                MoneyText(amount: abs(left))
                    .font(.system(size: 48, weight: .semibold, design: .rounded))
                    .foregroundStyle(left >= 0 ? Color.primary : Theme.negative)
                let progress = (spent / budgeted).doubleValue
                ProgressBar(value: progress, tint: Theme.budgetColor(progress: progress, warningAt: settings.budgetWarningThreshold))
                    .padding(.top, 4)
                Text(heroCaption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Spent this month").font(.subheadline).foregroundStyle(.secondary)
                MoneyText(amount: spent).font(.system(size: 48, weight: .semibold, design: .rounded))
                Button {
                    planSection = .budgets
                    selectedTab = .plan
                } label: {
                    Label("Set monthly budgets", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.top, 2)
            }
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private var heroCaption: String {
        let base = "\(settings.format(spent)) of \(settings.format(budgeted))"
        guard isCurrentMonth, left > 0 else { return base }
        if daysLeft == 1 { return "\(base) · last day of the month" }
        let perDay = left / Decimal(daysLeft)
        return "\(base) · \(settings.format(perDay))/day for \(daysLeft) day\(daysLeft == 1 ? "" : "s")"
    }

    private func alertBanner(_ category: BudgetCategory, ratio: Double) -> some View {
        let over = ratio >= 1
        return Button {
            planSection = .budgets
            selectedTab = .plan
        } label: {
            HStack(spacing: 10) {
                Image(systemName: over ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                Text(over ? "\(category.name) is over budget" : "\(category.name) is at \(Int(ratio * 100))% of budget")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .foregroundStyle(over ? Theme.negative : Theme.warning)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(over ? Theme.negative.opacity(0.1) : Theme.warningSoft,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var billsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Upcoming") {
                Button("See all") {
                    planSection = .bills
                    selectedTab = .plan
                }
            }
            VStack(spacing: 0) {
                ForEach(upcomingBills) { bill in
                    BillRow(bill: bill).padding(.vertical, 4)
                    if bill.id != upcomingBills.last?.id { Divider().padding(.leading, 48) }
                }
            }
            .card(padding: 12)
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Recent") {
                Button("See all") { selectedTab = .activity }
            }
            if recent.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "plus.circle").font(.title2).foregroundStyle(Theme.accent)
                    Text("Tap + to add your first expense, or connect a bank in You.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .card(padding: 24)
            } else {
                VStack(spacing: 0) {
                    ForEach(recent) { entry in
                        TransactionRow(entry: entry).padding(.vertical, 4)
                        if entry.id != recent.last?.id { Divider().padding(.leading, 48) }
                    }
                }
                .card(padding: 12)
            }
        }
    }
}

private struct StatTile: View {
    let title: String
    let amount: Decimal
    var kind: EntryKind? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            MoneyText(amount: amount)
                .font(.headline)
                .foregroundStyle(kind == .income ? Theme.positive : .primary)
        }
        .card(padding: 14)
        .accessibilityElement(children: .combine)
    }
}
