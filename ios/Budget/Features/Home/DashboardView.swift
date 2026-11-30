import SwiftData
import SwiftUI

struct DashboardView: View {
    @Binding var selectedTab: AppTab
    @Binding var planSection: PlanSection
    @Environment(\.modelContext) private var context
    @State private var month = Date.now

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    DashboardContent(month: month, selectedTab: $selectedTab, planSection: $planSection)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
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
    @Query private var accounts: [Account]
    @Query private var goals: [SavingsGoal]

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

    /// What's left in everyday budgets, leaving out fixed costs like rent and bills,
    /// so the per-day figure isn't inflated by a payment that hasn't gone out yet.
    private var everydayLeft: Decimal? {
        let everyday = categories.filter { category in
            !category.isIncome && (category.monthlyLimit ?? 0) > 0 && !DefaultData.fixedCostKeys.contains(category.key ?? "")
        }
        guard !everyday.isEmpty else { return nil }
        let ids = Set(everyday.map(\.id))
        let limit = everyday.compactMap(\.monthlyLimit).reduce(0, +)
        let used = monthEntries.filter { $0.countsTowardBudget && ($0.category.map { ids.contains($0.id) } ?? false) }
            .reduce(Decimal.zero) { $0 + $1.amount }
        return limit - used
    }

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
            budgetCard
            if let alert = topAlert { alertBanner(alert.category, ratio: alert.ratio) }
            if isCurrentMonth, let plan = goals.first(where: { $0.id == settings.homePlanGoalID }) {
                SavingsPlanCard(goal: plan)
            }
            if isCurrentMonth { InsightsCard() }
            SpendingCard(entries: monthEntries, month: month)
            if !upcomingBills.isEmpty { billsSection }
            recentSection
        }
    }

    // MARK: Sections

    private var hero: some View {
        BalanceCarousel(accounts: accounts, selectedTab: $selectedTab)
            .padding(.top, 8)
    }

    /// This month's budget: left to spend and a progress bar.
    private var budgetCard: some View {
        Button {
            planSection = .budgets
            selectedTab = .plan
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                if budgeted > 0 {
                    HStack(alignment: .firstTextBaseline) {
                        Text(left >= 0 ? "Left to spend" : "Over budget")
                            .font(.subheadline)
                            .foregroundStyle(left >= 0 ? Color.secondary : Theme.negative)
                        Spacer()
                        MoneyText(amount: abs(left))
                            .font(.headline)
                            .foregroundStyle(left >= 0 ? Color.primary : Theme.negative)
                    }
                    let progress = (spent / budgeted).doubleValue
                    ProgressBar(value: progress, tint: Theme.budgetColor(progress: progress, warningAt: settings.budgetWarningThreshold))
                    Text(heroCaption).font(.caption).foregroundStyle(.secondary)
                } else {
                    Label("Set monthly budgets", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
            }
            .card(padding: 14)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var heroCaption: String {
        let base = "\(settings.format(spent)) of \(settings.format(budgeted))"
        guard isCurrentMonth, left > 0 else { return base }
        if daysLeft == 1 { return "\(base) · last day of the month" }
        let available = everydayLeft ?? left
        guard available > 0 else { return base }
        let perDay = available / Decimal(daysLeft)
        return "\(base) · \(settings.format(perDay))/day for \(daysLeft) days"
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
                NavigationLink("See all") { TransactionsView() }
            }
            if recent.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "plus.circle").font(.title2).foregroundStyle(Theme.accent)
                    Text("Tap + to add your first expense.")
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

    private var isIncome: Bool { kind == .income }
    private var tint: Color { isIncome ? Theme.positive : Theme.accent }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isIncome ? "arrow.down.left" : "arrow.up.right")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                MoneyText(amount: amount)
                    .font(.headline)
                    .foregroundStyle(isIncome ? Theme.positive : .primary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .card(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// Swipe through balances: the total first, then the main account, then every other account.
private struct BalanceCarousel: View {
    let accounts: [Account]
    @Binding var selectedTab: AppTab
    @Environment(AppSettings.self) private var settings
    @State private var page: String? = "total"

    private var spendable: [Account] { accounts.filter(\.kind.isSpendable) }
    private var total: Decimal { spendable.reduce(0) { $0 + $1.balance } }
    private var owedOnCards: Decimal { accounts.filter { $0.kind == .credit }.reduce(0) { $0 + $1.balance } }

    /// Main account first, then spendable accounts, then cards, loans and investments.
    private var ordered: [Account] {
        accounts.sorted { a, b in
            let mainA = a.id == settings.mainAccountID, mainB = b.id == settings.mainAccountID
            if mainA != mainB { return mainA }
            if a.kind.isSpendable != b.kind.isSpendable { return a.kind.isSpendable }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if accounts.isEmpty {
                emptyCard
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        totalCard
                            .containerRelativeFrame(.horizontal)
                            .id("total")
                        ForEach(ordered) { account in
                            NavigationLink { TransactionsView(account: account) } label: { accountCard(account) }
                                .buttonStyle(.plain)
                                .containerRelativeFrame(.horizontal)
                                .id(account.id.uuidString)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .scrollPosition(id: $page)
                .frame(height: 132)
                pageDots
            }
        }
        .padding(20)
        .background(Theme.heroBackground)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Theme.accent.opacity(0.28), radius: 14, y: 8)
        .environment(\.colorScheme, .dark)
    }

    private var totalCard: some View {
        Button { selectedTab = .accounts } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("In your accounts").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                MoneyText(amount: total)
                    .font(.system(size: 48, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text("\(spendable.count) account\(spendable.count == 1 ? "" : "s")")
                    if owedOnCards > 0 { Text("· \(settings.format(owedOnCards)) owed on cards") }
                    Spacer()
                    if accounts.count > 0 {
                        Text("Swipe")
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Total in your accounts, \(settings.format(total))")
        .accessibilityHint("Swipe left to see each account")
    }

    private func accountCard(_ account: Account) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: account.kind.symbol).font(.caption)
                Text(account.displayName).lineLimit(1)
                if account.id == settings.mainAccountID {
                    Text("Main")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.22), in: Capsule())
                        .accessibilityLabel("Main account")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.85))
            MoneyText(amount: account.balance)
                .font(.system(size: 48, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            HStack(spacing: 4) {
                Text(account.kind.isLiability ? "Owed" : [account.institution, account.kind.label].compactMap { $0 }.joined(separator: " · "))
                Spacer()
                Text("Details").fontWeight(.semibold)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
            }
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            dot(selected: page == "total" || page == nil)
            ForEach(ordered) { account in dot(selected: page == account.id.uuidString) }
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: page)
        .accessibilityHidden(true)
    }

    private func dot(selected: Bool) -> some View {
        Capsule()
            .fill(selected ? Color.white : Color.white.opacity(0.35))
            .frame(width: selected ? 16 : 6, height: 6)
    }

    private var emptyCard: some View {
        Button { selectedTab = .accounts } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("In your accounts").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                Text("Add your bank account").font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Add an account in the Accounts tab to see your balance here.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
