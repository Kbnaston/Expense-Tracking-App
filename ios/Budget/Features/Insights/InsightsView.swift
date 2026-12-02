import SwiftData
import SwiftUI

/// The cost-cutting tips for this month, worked out once from the user's data.
struct InsightsSnapshot {
    var ideas: [Insights.SavingsIdea]

    @MainActor
    static func build(entries: [LedgerEntry], bills: [Bill], categories: [BudgetCategory], hidden: Set<String>,
                      now: Date = .now, calendar: Calendar = .current) -> InsightsSnapshot {
        let txns = entries.map(Insights.Txn.init)
        let billInfos = bills.map(Insights.BillInfo.init)
        let subscriptions = Insights.subscriptions(bills: billInfos, recurring: Insights.recurring(txns, now: now, calendar: calendar))

        let month = MonthRange.interval(containing: now, calendar: calendar)
        let thisMonth = txns.filter { $0.date >= month.start && $0.date < month.end }
        let history = MonthRange.trailing(4, from: now, calendar: calendar).dropLast().map { range in
            txns.filter { $0.date >= range.start && $0.date < range.end }
        }
        let elapsed = MonthRange.elapsedFraction(of: month, now: now)
        let trends = Insights.trends(thisMonth: thisMonth, history: Array(history), elapsedFraction: elapsed)

        let income = thisMonth.filter { $0.kind == .income && !$0.isExcluded }.reduce(Decimal.zero) { $0 + $1.amount }
        let spent = thisMonth.filter { $0.kind == .expense && !$0.isExcluded }.reduce(Decimal.zero) { $0 + $1.amount }
        let budgets = categories.compactMap { category in
            category.monthlyLimit.map {
                Insights.BudgetInfo(categoryID: category.id, limit: $0,
                                    isFixed: DefaultData.fixedCostKeys.contains(category.key ?? ""))
            }
        }
        let fixedIDs = Set(categories.filter { DefaultData.fixedCostKeys.contains($0.key ?? "") }.map(\.id))
        let fixedSpent = thisMonth.filter { $0.kind == .expense && !$0.isExcluded && ($0.categoryID.map(fixedIDs.contains) ?? false) }
            .reduce(Decimal.zero) { $0 + $1.amount }
        let daysLeft = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: month.end).day ?? 0
        let ideas = Insights.savingsIdeas(
            budgets: budgets, spentByCategory: Insights.totalsByCategory(thisMonth), elapsedFraction: elapsed,
            daysLeft: daysLeft, leftover: Insights.projectedLeftover(incomeSoFar: income, spentSoFar: spent, fixedSoFar: fixedSpent,
                                                                     elapsedFraction: elapsed),
            trendsUp: trends.up, subscriptions: subscriptions,
            monthKey: Insights.monthKey(for: now, calendar: calendar), hidden: hidden)
        return InsightsSnapshot(ideas: ideas)
    }
}

extension Insights.Txn {
    init(_ entry: LedgerEntry) {
        self.init(date: entry.date, amount: entry.amount, kind: entry.kind, merchant: entry.merchant,
                  categoryID: entry.category?.id, isExcluded: entry.isExcluded)
    }
}

extension Insights.BillInfo {
    init(_ bill: Bill) {
        self.init(id: bill.id, name: bill.name, amount: bill.amount, nextDue: bill.nextDueDate,
                  frequency: bill.frequency, isSubscription: bill.isSubscription)
    }
}

/// Wording for a tip, shared by the Insights page and the Home card.
struct TipText {
    var symbol: String
    var tint: Color
    var title: String
    var detail: String
    /// One line for the Home card.
    var short: String

    @MainActor
    init(_ idea: Insights.SavingsIdea, categoryName: (UUID?) -> String, settings: AppSettings) {
        let amount = settings.format(idea.amount)
        let name = categoryName(idea.categoryID)
        let days = (idea.daysLeft ?? 0) == 1 ? "1 day" : "\(idea.daysLeft ?? 0) days"
        switch idea.kind {
        case .spendingOverIncome:
            symbol = "exclamationmark.triangle"; tint = Theme.negative
            title = "Spending is ahead of income"
            detail = "At this pace you'll spend about \(amount) more than you've earned this month. Pause extras like eating out and shopping until next month."
            short = "Spending is ahead of income this month"
        case .overBudget:
            symbol = "xmark.octagon"; tint = Theme.negative
            title = "\(name) is \(amount) over budget"
            detail = "Try to hold off on \(name.lowercased()) for the \(days) left this month, or cover it by spending less elsewhere."
            short = title
        case .slowDown:
            symbol = "gauge.with.dots.needle.67percent"; tint = Theme.warning
            title = "Go easy on \(name)"
            detail = "Only \(amount) left for the \(days) left this month. That's about \(settings.format(idea.perDay ?? 0)) a day."
            short = "\(name): \(amount) left, about \(settings.format(idea.perDay ?? 0)) a day"
        case .trimCategory:
            symbol = "scissors"; tint = Theme.accent
            title = "Bring \(name) back to usual"
            detail = "You're spending more than normal here. Sticking to your usual amount for the rest of the month would keep about \(amount) in your pocket."
            short = "\(name) is higher than usual this month"
        case .reviewSubscription:
            let sub = idea.subscriptionName ?? "your biggest subscription"
            symbol = "repeat"; tint = Theme.accent
            title = "Review \(sub)"
            detail = "It costs about \(amount) a year. If you rarely use it, cancelling would save that. Still use it? Hide this tip."
            short = "Review \(sub): \(amount) a year"
        }
    }
}

// MARK: - Insights page

struct InsightsView: View {
    @Environment(AppSettings.self) private var settings
    @Query(InsightsView.recentEntries) private var entries: [LedgerEntry]
    @Query private var bills: [Bill]
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @Query(sort: \SavingsGoal.createdAt) private var goals: [SavingsGoal]
    @State private var showPlanner = false
    @State private var paywall: PlusFeature?
    @Environment(PlusStore.self) private var plus

    private func openCoach() {
        if plus.isPlus { showPlanner = true } else { paywall = .savingsCoach }
    }

    /// The last six months are enough for every tip and for planning.
    static var recentEntries: FetchDescriptor<LedgerEntry> {
        let cutoff = Calendar.current.date(byAdding: .month, value: -6, to: .now) ?? .distantPast
        return FetchDescriptor(predicate: #Predicate { $0.date >= cutoff }, sortBy: [SortDescriptor(\.date)])
    }

    private var planGoal: SavingsGoal? {
        goals.first { $0.id == settings.homePlanGoalID }
    }

    /// Tips hidden by the user (detected subscriptions hidden in Bills don't count here).
    private var hiddenTipCount: Int { settings.hiddenTips.filter { !$0.hasPrefix("detected-") }.count }

    var body: some View {
        let ideas = InsightsSnapshot.build(entries: entries, bills: bills, categories: categories, hidden: settings.hiddenTips).ideas
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if plus.isPlus {
                    monthReview
                    yearReview
                }
                tipsSection(ideas)
                if plus.isPlus {
                    HabitsSection(entries: entries)
                } else {
                    PlusUpsellCard(feature: .insights)
                }
                planSection
                Label("Worked out on this iPhone from what you've entered. Estimates, not financial advice.",
                      systemImage: "lock.iphone")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(Theme.background)
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showPlanner) { SavingsCoachView() }
        .sheet(item: $paywall) { PaywallView(highlight: $0) }
        .onAppear { settings.pruneHiddenTips() }
    }

    // MARK: Reviews

    /// A full month (last month to start with), compared with the month before.
    private var monthReview: some View { MonthReviewSection(categories: categories) }

    /// In December, the year so far; in January, the whole of last year.
    @ViewBuilder
    private var yearReview: some View {
        let calendar = Calendar.current
        let month = calendar.component(.month, from: .now)
        if month == 12 || month == 1,
           let year = calendar.dateInterval(of: .year, for: month == 1 ? calendar.date(byAdding: .year, value: -1, to: .now)! : .now) {
            let label = year.start.formatted(.dateTime.year())
            YearReviewSection(year: year, title: month == 12 ? "\(label) so far" : "\(label) in review")
        }
    }

    // MARK: Savings plan

    private var planSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Savings plan") {
                if planGoal != nil { Button("New plan") { openCoach() } }
            }
            if let goal = planGoal {
                NavigationLink { GoalDetailView(goal: goal) } label: { GoalCard(goal: goal) }
                    .buttonStyle(.plain)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "target").font(.title2).foregroundStyle(Theme.accent)
                        Text("Saving for something? Tell Pebble how much and by when, and it works out what to put aside each month and where to spend less.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Button { openCoach() } label: {
                        Text("Make a savings plan").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                }
                .card(padding: 16)
            }
        }
    }

    // MARK: Ways to save

    @ViewBuilder
    private func tipsSection(_ ideas: [Insights.SavingsIdea]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Ways to save")
            if ideas.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "leaf").font(.title3).foregroundStyle(Theme.accent).frame(width: 28)
                    Text("Nothing to cut back on right now. Tips appear here when a budget runs low or spending climbs.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .card(padding: 16)
            } else {
                ForEach(ideas) { idea in
                    TipCard(text: TipText(idea, categoryName: name, settings: settings)) {
                        withAnimation(.snappy) { _ = settings.hiddenTips.insert(idea.key) }
                    }
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            if hiddenTipCount > 0 {
                Button("Show \(hiddenTipCount) hidden tip\(hiddenTipCount == 1 ? "" : "s")") {
                    withAnimation(.snappy) { settings.hiddenTips = settings.hiddenTips.filter { $0.hasPrefix("detected-") } }
                }
                .font(.footnote)
                .padding(.horizontal, 4)
            }
        }
    }

    private func name(_ id: UUID?) -> String {
        categories.first { $0.id == id }?.name ?? "This category"
    }
}

private struct TipCard: View {
    let text: TipText
    let onHide: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: text.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(text.tint)
                .frame(width: 30, height: 30)
                .background(text.tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(text.title).font(.subheadline.weight(.semibold))
                Text(text.detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: onHide) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Theme.subtleFill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide this tip")
        }
        .card(padding: 14)
    }
}

// MARK: - Home card

/// Up to two tips right now, with a link to the full page.
struct InsightsCard: View {
    @Query(InsightsView.recentEntries) private var entries: [LedgerEntry]
    @Query private var bills: [Bill]
    @Query private var categories: [BudgetCategory]
    @Environment(AppSettings.self) private var settings

    var body: some View {
        // Over-budget categories already have their own banner on Home.
        let tips = InsightsSnapshot.build(entries: entries, bills: bills, categories: categories, hidden: settings.hiddenTips)
            .ideas.filter { $0.kind != .overBudget }.prefix(2)
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Ways to save") {
                NavigationLink("See all") { InsightsView() }
            }
            NavigationLink { InsightsView() } label: {
                VStack(alignment: .leading, spacing: 12) {
                    if tips.isEmpty {
                        line(symbol: "checkmark.circle", tint: Theme.positive, text: "No tips right now. You're on track this month.")
                    }
                    ForEach(tips) { idea in
                        let text = TipText(idea, categoryName: name, settings: settings)
                        line(symbol: text.symbol, tint: text.tint, text: text.short)
                    }
                }
                .card(padding: 16)
            }
            .buttonStyle(.plain)
        }
    }

    private func line(symbol: String, tint: Color, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 22)
            Text(text).font(.subheadline).foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
    }

    private func name(_ id: UUID?) -> String {
        categories.first { $0.id == id }?.name ?? "This category"
    }
}

/// Month in review with arrows to look back at any of the last 12 months.
private struct MonthReviewSection: View {
    let categories: [BudgetCategory]
    @State private var month: Date = MonthRange.interval(containing: .now).start.addingTimeInterval(-1)

    private var latest: Date { MonthRange.interval(containing: .now).start.addingTimeInterval(-1) }
    private var earliest: Date { Calendar.current.date(byAdding: .month, value: -11, to: latest) ?? latest }

    var body: some View {
        VStack(spacing: 8) {
            MonthPicker(month: $month, latest: latest, earliest: earliest)
                .frame(maxWidth: .infinity)
            MonthReviewContent(month: month, categories: categories)
                .id(MonthRange.interval(containing: month).start)
        }
    }
}

private struct MonthReviewContent: View {
    let month: DateInterval
    let previous: DateInterval
    let categories: [BudgetCategory]
    @Query private var entries: [LedgerEntry]

    init(month date: Date, categories: [BudgetCategory]) {
        let month = MonthRange.interval(containing: date)
        let previous = MonthRange.interval(containing: month.start.addingTimeInterval(-1))
        self.month = month
        self.previous = previous
        self.categories = categories
        let start = previous.start, end = month.end
        _entries = Query(filter: #Predicate<LedgerEntry> { $0.date >= start && $0.date < end })
    }

    var body: some View {
        let budgets = categories.compactMap { category in
            category.monthlyLimit.map {
                Insights.BudgetInfo(categoryID: category.id, limit: $0,
                                    isFixed: DefaultData.fixedCostKeys.contains(category.key ?? ""))
            }
        }
        if let review = Habits.review(entries.map(Insights.Txn.init), interval: month, previous: previous, budgets: budgets) {
            ReviewCard(title: "\(month.start.formatted(.dateTime.month(.wide))) in review",
                       comparedTo: previous.start.formatted(.dateTime.month(.wide)),
                       review: review, categories: categories)
        } else {
            Text("Nothing recorded in \(month.start.formatted(.dateTime.month(.wide).year())).")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .card(padding: 16)
        }
    }
}
