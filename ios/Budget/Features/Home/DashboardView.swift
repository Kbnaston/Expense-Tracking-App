import Charts
import SwiftData
import SwiftUI

struct DashboardView: View {
    @Binding var selectedTab: AppTab
    @Environment(BankSyncService.self) private var bankSync
    @Environment(AuthService.self) private var auth
    @Environment(\.modelContext) private var context
    @State private var month = Date.now
    @State private var showSettings = false
    @State private var showAddTransaction = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if bankSync.isSyncing {
                        ProgressView("Syncing accounts…").font(.footnote)
                    }
                    if let error = bankSync.lastError {
                        ErrorBanner(message: error).card(padding: 12)
                    }
                    MonthPicker(month: $month)
                    DashboardContent(interval: MonthRange.interval(containing: month), selectedTab: $selectedTab)
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .navigationTitle(greeting)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAddTransaction = true } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .accessibilityLabel("Add transaction")
                }
            }
            .refreshable { await bankSync.sync(context: context) }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showAddTransaction) { TransactionEditorView(entry: nil) }
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }
}

private struct DashboardContent: View {
    let interval: DateInterval
    @Binding var selectedTab: AppTab
    @Environment(AppSettings.self) private var settings
    @Query private var monthEntries: [LedgerEntry]
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @Query(sort: \Bill.nextDueDate) private var bills: [Bill]
    @Query(filter: #Predicate<SavingsGoal> { !$0.isArchived }, sort: \SavingsGoal.createdAt) private var goals: [SavingsGoal]
    @Query private var accounts: [Account]
    @Query(DashboardContent.recentDescriptor) private var recent: [LedgerEntry]

    static var recentDescriptor: FetchDescriptor<LedgerEntry> {
        var descriptor = FetchDescriptor<LedgerEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 5
        return descriptor
    }

    init(interval: DateInterval, selectedTab: Binding<AppTab>) {
        self.interval = interval
        _selectedTab = selectedTab
        let start = interval.start
        let end = interval.end
        _monthEntries = Query(filter: #Predicate<LedgerEntry> { $0.date >= start && $0.date < end },
                              sort: \LedgerEntry.date, order: .reverse)
    }

    private var spent: Decimal { monthEntries.filter(\.countsTowardBudget).reduce(0) { $0 + $1.amount } }
    private var income: Decimal { monthEntries.filter { $0.kind == .income && !$0.isExcluded }.reduce(0) { $0 + $1.amount } }
    private var budgeted: Decimal { categories.filter { !$0.isIncome }.compactMap(\.monthlyLimit).reduce(0, +) }

    private var spendByCategory: [CategorySpend] { CategorySpend.group(monthEntries) }

    private var categoryAlerts: [CategoryUsage] {
        categories.compactMap { category -> CategoryUsage? in
            guard !category.isIncome, let limit = category.monthlyLimit, limit > 0 else { return nil }
            let ratio = (category.spent(in: interval) / limit).doubleValue
            return ratio >= settings.budgetWarningThreshold ? CategoryUsage(category: category, ratio: ratio) : nil
        }
        .sorted { $0.ratio > $1.ratio }
    }

    private var upcomingBills: [Bill] {
        let horizon = Calendar.current.date(byAdding: .day, value: 14, to: .now) ?? .now
        return Array(bills.filter { $0.nextDueDate <= horizon }.prefix(3))
    }

    var body: some View {
        VStack(spacing: 16) {
            summaryCard
            if !categoryAlerts.isEmpty { alertsCard }
            spendingCard
            if !upcomingBills.isEmpty { billsCard }
            if !goals.isEmpty { goalsCard }
            recentCard
            accountsCard
        }
    }

    // MARK: Cards

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Spent this month").font(.subheadline).foregroundStyle(.secondary)
            MoneyText(amount: spent).font(.system(size: 40, weight: .bold, design: .rounded))
            if budgeted > 0 {
                let progress = (spent / budgeted).doubleValue
                ProgressBar(value: progress, tint: Theme.budgetColor(progress: progress, warningAt: settings.budgetWarningThreshold), height: 10)
                HStack {
                    let left = budgeted - spent
                    Text(left >= 0 ? "\(settings.format(left)) left" : "\(settings.format(-left)) over")
                        .foregroundStyle(left >= 0 ? Color.secondary : Theme.negative)
                    Spacer()
                    Text("of \(settings.format(budgeted))").foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
            } else {
                Button { selectedTab = .budgets } label: {
                    Label("Set monthly budgets", systemImage: "plus.circle")
                }
                .font(.subheadline.weight(.semibold))
            }
            Divider()
            HStack {
                Label("Income", systemImage: "arrow.down.circle.fill").foregroundStyle(Theme.positive)
                Spacer()
                MoneyText(amount: income)
            }
            .font(.subheadline)
        }
        .card(padding: 20)
        .accessibilityElement(children: .combine)
    }

    private var alertsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(categoryAlerts.prefix(3)) { usage in
                let category = usage.category
                let ratio = usage.ratio
                HStack(spacing: 12) {
                    Image(systemName: ratio >= 1 ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(ratio >= 1 ? Theme.negative : Theme.warning)
                    Group {
                        if ratio >= 1 {
                            Text("**\(category.name)** is over budget")
                        } else {
                            Text("**\(category.name)** is at \(Int(ratio * 100))% of budget")
                        }
                    }
                    .font(.subheadline)
                    Spacer()
                }
            }
        }
        .card()
        .onTapGesture { selectedTab = .budgets }
    }

    private var spendingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Spending") {
                Button("Budgets") { selectedTab = .budgets }
            }
            if spendByCategory.isEmpty {
                ContentUnavailableView("No spending yet", systemImage: "chart.pie",
                                       description: Text("Expenses for this month will appear here."))
            } else {
                HStack(alignment: .center, spacing: 16) {
                    Chart(spendByCategory) { item in
                        SectorMark(angle: .value("Spent", item.amount.doubleValue), innerRadius: .ratio(0.62), angularInset: 1.5)
                            .cornerRadius(4)
                            .foregroundStyle(Color(hex: item.category?.colorHex ?? "#8E8E93"))
                    }
                    .chartLegend(.hidden)
                    .frame(width: 140, height: 140)
                    .accessibilityLabel("Spending by category chart")

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(spendByCategory.prefix(5)) { item in
                            HStack(spacing: 8) {
                                Circle().fill(Color(hex: item.category?.colorHex ?? "#8E8E93")).frame(width: 8, height: 8)
                                Text(item.category?.name ?? "Uncategorized").lineLimit(1)
                                Spacer(minLength: 4)
                                Text(settings.compact(item.amount)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .font(.footnote)
                        }
                    }
                }
            }
        }
        .card()
    }

    private var billsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Upcoming bills") {
                Button("See all") { selectedTab = .bills }
            }
            ForEach(upcomingBills) { bill in
                BillRow(bill: bill)
            }
        }
        .card()
    }

    private var goalsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Goals") {
                Button("See all") { selectedTab = .goals }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(goals) { goal in
                        VStack(spacing: 8) {
                            ZStack {
                                ProgressRing(progress: goal.progress, color: Color(hex: goal.colorHex), lineWidth: 7)
                                Image(systemName: goal.symbol).foregroundStyle(Color(hex: goal.colorHex))
                            }
                            .frame(width: 64, height: 64)
                            Text(goal.name).font(.caption.weight(.medium)).lineLimit(1)
                            Text("\(Int(goal.progress * 100))%").font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(width: 84)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .card()
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Recent activity") {
                Button("See all") { selectedTab = .activity }
            }
            if recent.isEmpty {
                Text("Add a transaction or connect an account to get started.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(recent) { entry in
                    TransactionRow(entry: entry)
                    if entry.id != recent.last?.id { Divider().padding(.leading, 48) }
                }
            }
        }
        .card()
    }

    private var accountsCard: some View {
        NavigationLink {
            AccountsView()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "building.columns.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Accounts").font(.headline)
                    Text(accounts.isEmpty ? "Connect a bank or add an account" : "Net worth \(settings.format(accounts.reduce(0) { $0 + $1.netValue }))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.primary)
        }
        .card()
    }
}
