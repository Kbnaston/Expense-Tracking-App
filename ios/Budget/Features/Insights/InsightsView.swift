import Charts
import SwiftData
import SwiftUI

/// Everything the Insights screens show, worked out once from the user's data.
struct InsightsSnapshot {
    var runway: Insights.Runway?
    var subscriptions: Insights.SubscriptionReport
    var trendsUp: [Insights.Trend]
    var trendsDown: [Insights.Trend]
    var spikes: [Insights.Spike]
    var ideas: [Insights.SavingsIdea]
    var leftover: Decimal?

    @MainActor
    static func build(entries: [LedgerEntry], bills: [Bill], goals: [SavingsGoal], accounts: [Account],
                      now: Date = .now, calendar: Calendar = .current) -> InsightsSnapshot {
        let txns = entries.map {
            Insights.Txn(date: $0.date, amount: $0.amount, kind: $0.kind, merchant: $0.merchant,
                         categoryID: $0.category?.id, isExcluded: $0.isExcluded)
        }
        let billInfos = bills.map {
            Insights.BillInfo(id: $0.id, name: $0.name, amount: $0.amount, nextDue: $0.nextDueDate,
                              frequency: $0.frequency, isSubscription: $0.isSubscription)
        }

        let recurringOut = Insights.recurring(txns, kind: .expense, now: now, calendar: calendar)
        let recurringIn = Insights.recurring(txns, kind: .income, now: now, calendar: calendar)
        let subscriptions = Insights.subscriptions(bills: billInfos, recurring: recurringOut)

        let spendable = accounts.filter(\.kind.isSpendable)
        let runway = spendable.isEmpty ? nil : Insights.runway(
            startBalance: spendable.reduce(0) { $0 + $1.balance }, bills: billInfos,
            recurringIncome: recurringIn, recentTxns: txns, now: now, calendar: calendar)

        let month = MonthRange.interval(containing: now, calendar: calendar)
        let thisMonth = txns.filter { $0.date >= month.start && $0.date < month.end }
        let history = MonthRange.trailing(4, from: now, calendar: calendar).dropLast().map { range in
            txns.filter { $0.date >= range.start && $0.date < range.end }
        }
        let elapsed = MonthRange.elapsedFraction(of: month, now: now)
        let trends = Insights.trends(thisMonth: thisMonth, history: Array(history), elapsedFraction: elapsed)
        let spikes = Insights.spikes(thisMonth: thisMonth, history: history.flatMap { $0 })

        let income = thisMonth.filter { $0.kind == .income && !$0.isExcluded }.reduce(Decimal.zero) { $0 + $1.amount }
        let spent = thisMonth.filter { $0.kind == .expense && !$0.isExcluded }.reduce(Decimal.zero) { $0 + $1.amount }
        let savedToGoals = goals.flatMap(\.contributions)
            .filter { $0.date >= month.start && $0.date < month.end && $0.amount > 0 }
            .reduce(Decimal.zero) { $0 + $1.amount }
        let leftover = Insights.projectedLeftover(incomeSoFar: income, spentSoFar: spent, elapsedFraction: elapsed,
                                                  savedToGoalsThisMonth: savedToGoals)
        let goalInfos = goals.filter { !$0.isArchived }.map {
            Insights.GoalInfo(id: $0.id, name: $0.name, remaining: max($0.target - $0.saved, 0),
                              monthlyNeeded: GoalMath.monthlyNeeded(target: $0.target, saved: $0.saved, deadline: $0.targetDate, now: now),
                              deadline: $0.targetDate)
        }
        let ideas = Insights.savingsIdeas(leftover: leftover, goals: goalInfos, trendsUp: trends.up, subscriptions: subscriptions)

        return InsightsSnapshot(runway: runway, subscriptions: subscriptions, trendsUp: trends.up, trendsDown: trends.down,
                                spikes: spikes, ideas: ideas, leftover: leftover)
    }
}

// MARK: - Insights page

struct InsightsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(InsightsView.recentEntries) private var entries: [LedgerEntry]
    @Query(sort: \Bill.nextDueDate) private var bills: [Bill]
    @Query(sort: \SavingsGoal.createdAt) private var goals: [SavingsGoal]
    @Query private var accounts: [Account]
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @State private var confirmation: String?

    /// The last six months are enough for every insight.
    static var recentEntries: FetchDescriptor<LedgerEntry> {
        let cutoff = Calendar.current.date(byAdding: .month, value: -6, to: .now) ?? .distantPast
        return FetchDescriptor(predicate: #Predicate { $0.date >= cutoff }, sortBy: [SortDescriptor(\.date)])
    }

    private var snapshot: InsightsSnapshot {
        InsightsSnapshot.build(entries: entries, bills: bills, goals: goals, accounts: accounts)
    }

    var body: some View {
        let snapshot = snapshot
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Label("Worked out on this iPhone from what you've entered. Estimates, not financial advice.",
                      systemImage: "lock.iphone")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                runwaySection(snapshot.runway)
                patternsSection(snapshot)
                subscriptionsSection(snapshot.subscriptions)
                savingsSection(snapshot.ideas)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(Theme.background)
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.large)
        .overlay(alignment: .bottom) {
            if let confirmation {
                Label(confirmation, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: confirmation)
    }

    // MARK: Cash runway

    @ViewBuilder
    private func runwaySection(_ runway: Insights.Runway?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Cash runway")
            if let runway, let lowest = runway.lowest {
                VStack(alignment: .leading, spacing: 12) {
                    RunwayHeadline(runway: runway)
                    Chart {
                        ForEach(runway.points) { point in
                            AreaMark(x: .value("Day", point.date), y: .value("Balance", point.balance.doubleValue))
                                .foregroundStyle(Theme.accent.opacity(0.12))
                            LineMark(x: .value("Day", point.date), y: .value("Balance", point.balance.doubleValue))
                                .foregroundStyle(Theme.accent)
                                .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                        RuleMark(y: .value("Zero", 0)).foregroundStyle(Theme.negative.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        PointMark(x: .value("Day", lowest.date), y: .value("Balance", lowest.balance.doubleValue))
                            .foregroundStyle(lowest.balance < 0 ? Theme.negative : Theme.warning)
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            AxisGridLine()
                            AxisValueLabel { if let v = value.as(Double.self) { Text(settings.compact(Decimal(v))) } }
                        }
                    }
                    .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                    .frame(height: 170)
                    .accessibilityLabel("Projected balance for the next 30 days")

                    let upcoming = runway.events.prefix(5)
                    if !upcoming.isEmpty {
                        Divider()
                        Text("Coming up").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        ForEach(upcoming) { event in
                            HStack {
                                Text(event.date.formatted(.dateTime.day().month(.abbreviated)))
                                    .font(.caption).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                                Text(event.name).font(.subheadline).lineLimit(1)
                                Spacer()
                                Text((event.amount > 0 ? "+" : "−") + settings.format(abs(event.amount)))
                                    .font(.subheadline.weight(.medium)).monospacedDigit()
                                    .foregroundStyle(event.amount > 0 ? Theme.positive : .primary)
                            }
                        }
                    }
                    Text("Includes your bills and regular income, plus everyday spending of about \(settings.format(runway.dailySpend)) a day (your last 30 days).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .card(padding: 16)
            } else {
                emptyCard(symbol: "building.columns", text: "Add a bank, savings, e-wallet or cash account in the Accounts tab to see where your balance is heading.")
            }
        }
    }

    // MARK: Spending patterns

    @ViewBuilder
    private func patternsSection(_ s: InsightsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Spending patterns")
            if s.trendsUp.isEmpty && s.trendsDown.isEmpty && s.spikes.isEmpty {
                emptyCard(symbol: "chart.line.uptrend.xyaxis",
                          text: "Nothing unusual this month. Patterns show up once there's a month or two of history and about a week of this month.")
            } else {
                VStack(spacing: 0) {
                    ForEach(s.trendsUp) { trend in
                        InsightRow(symbol: "arrow.up.right", tint: Theme.warning,
                                   title: "\(name(trend.categoryID)) is running high",
                                   detail: "On pace for \(settings.format(trend.projected)) this month, about \(percent(trend.change)) more than your usual \(settings.format(trend.usual)).")
                    }
                    ForEach(s.spikes.prefix(3)) { spike in
                        InsightRow(symbol: "exclamationmark.circle", tint: Theme.warning,
                                   title: "Large purchase: \(spike.merchant)",
                                   detail: "\(settings.format(spike.amount)) on \(spike.date.formatted(.dateTime.day().month(.abbreviated))), much more than a typical \(name(spike.categoryID)) purchase (\(settings.format(spike.typical))).")
                    }
                    ForEach(s.trendsDown) { trend in
                        InsightRow(symbol: "arrow.down.right", tint: Theme.positive,
                                   title: "\(name(trend.categoryID)) is down",
                                   detail: "On pace for \(settings.format(trend.projected)), about \(percent(-trend.change)) less than usual. Nice.")
                    }
                }
                .card(padding: 12)
            }
        }
    }

    // MARK: Subscriptions

    @ViewBuilder
    private func subscriptionsSection(_ report: Insights.SubscriptionReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Subscription check")
            if report.items.isEmpty {
                emptyCard(symbol: "repeat", text: "No subscriptions found yet. Mark bills as subscriptions, or they'll be spotted once a charge repeats.")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(report.items.count) subscription\(report.items.count == 1 ? "" : "s")").font(.subheadline).foregroundStyle(.secondary)
                            MoneyText(amount: report.monthlyTotal).font(.title2.weight(.semibold))
                            Text("a month · \(settings.format(report.yearlyTotal)) a year").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.bottom, 8)
                    ForEach(report.items) { item in
                        Divider()
                        SubscriptionRow(item: item, onTrack: { track(item) })
                    }
                    Text("Budget can't see whether you still use a service. Look over the yearly costs and cancel anything you don't need with the provider.")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 10)
                }
                .card(padding: 16)
            }
        }
    }

    // MARK: Savings ideas

    @ViewBuilder
    private func savingsSection(_ ideas: [Insights.SavingsIdea]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Savings ideas")
            if ideas.isEmpty {
                emptyCard(symbol: "leaf", text: "Ideas appear once this month has some income and spending recorded.")
            } else {
                VStack(spacing: 12) {
                    ForEach(ideas) { idea in ideaCard(idea) }
                }
            }
        }
    }

    @ViewBuilder
    private func ideaCard(_ idea: Insights.SavingsIdea) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch idea.kind {
            case .moveLeftover:
                InsightRow(symbol: "arrow.right.circle", tint: Theme.positive,
                           title: idea.goalName.map { "Put \(settings.format(idea.amount)) toward \($0)" } ?? "Set aside \(settings.format(idea.amount))",
                           detail: "At your current pace you'll have money left at the end of the month. This is about half of it, so you keep a buffer.",
                           padded: false)
                if let goalID = idea.goalID, let goal = goals.first(where: { $0.id == goalID }) {
                    Button { deposit(idea.amount, to: goal) } label: {
                        Text("Add \(settings.format(idea.amount)) to \(goal.name)").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                } else {
                    Text("Create a goal in Plan › Goals to put it toward something.").font(.caption).foregroundStyle(.secondary)
                }
            case .trimCategory:
                InsightRow(symbol: "scissors", tint: Theme.accent,
                           title: "Bring \(name(idea.categoryID)) back to usual",
                           detail: "Spending your normal amount for the rest of the month would keep about \(settings.format(idea.amount)) in your pocket.",
                           padded: false)
            case .reviewSubscription:
                InsightRow(symbol: "repeat", tint: Theme.accent,
                           title: "Review \(idea.subscriptionName ?? "your biggest subscription")",
                           detail: "It costs about \(settings.format(idea.amount)) a year. If you rarely use it, cancelling would save that.",
                           padded: false)
            }
        }
        .card(padding: 14)
    }

    // MARK: Helpers

    private func emptyCard(symbol: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Theme.accent).frame(width: 28)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .card(padding: 16)
    }

    private func name(_ id: UUID?) -> String {
        categories.first { $0.id == id }?.name ?? "This category"
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private func deposit(_ amount: Decimal, to goal: SavingsGoal) {
        let item = GoalContribution(amount: amount, note: "From Insights")
        context.insert(item)
        item.goal = goal
        try? context.save()
        flash("Added \(settings.format(amount)) to \(goal.name)")
    }

    /// Adds a repeating charge to Bills as a subscription, so it gets reminders and appears in the runway.
    private func track(_ item: Insights.SubscriptionReport.Item) {
        let bill = Bill(name: item.name, amount: item.monthlyCost, nextDueDate: item.nextDue ?? .now, frequency: .monthly,
                        isSubscription: true)
        bill.category = categories.first { $0.key == "subscriptions" }
        context.insert(bill)
        try? context.save()
        if settings.billRemindersEnabled { NotificationManager.shared.scheduleReminder(for: bill) }
        flash("\(item.name) added to Bills")
    }

    private func flash(_ message: String) {
        confirmation = message
        Task {
            try? await Task.sleep(for: .seconds(2))
            if confirmation == message { confirmation = nil }
        }
    }
}

// MARK: - Pieces

private struct RunwayHeadline: View {
    let runway: Insights.Runway
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if let out = runway.runsOutOn {
            Label("Could run low around \(out.formatted(.dateTime.day().month(.wide)))", systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(Theme.negative)
            Text("At this pace your accounts dip below zero before more money comes in.").font(.subheadline).foregroundStyle(.secondary)
        } else if let lowest = runway.lowest, let end = runway.endBalance {
            VStack(alignment: .leading, spacing: 4) {
                Text("Lowest point: \(settings.format(lowest.balance)) on \(lowest.date.formatted(.dateTime.day().month(.abbreviated)))")
                    .font(.headline)
                Text("About \(settings.format(end)) in 30 days if things carry on as usual.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct InsightRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    var padded = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, padded ? 8 : 0)
        .accessibilityElement(children: .combine)
    }
}

private struct SubscriptionRow: View {
    let item: Insights.SubscriptionReport.Item
    let onTrack: () -> Void
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.body)
                    if let due = item.nextDue {
                        Text("Next around \(due.formatted(.dateTime.day().month(.abbreviated)))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(settings.format(item.monthlyCost))/mo").font(.subheadline.weight(.medium)).monospacedDigit()
                    Text("\(settings.format(item.yearlyCost))/yr").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if let increase = item.priceIncrease {
                tag("Price went up by \(settings.format(increase))", color: Theme.warning)
            }
            if item.chargedTwice {
                tag("Charged twice this cycle. Check it isn't a duplicate.", color: Theme.negative)
            }
            if item.untracked {
                HStack {
                    tag("Repeating charge, not in your Bills", color: Theme.accent)
                    Spacer()
                    Button("Add to Bills", action: onTrack).font(.caption.weight(.semibold))
                }
            }
        }
        .padding(.vertical, 10)
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
}

// MARK: - Home card

/// The two most useful insights right now, with a link to the full page.
struct InsightsCard: View {
    @Query(InsightsView.recentEntries) private var entries: [LedgerEntry]
    @Query private var bills: [Bill]
    @Query private var goals: [SavingsGoal]
    @Query private var accounts: [Account]
    @Query private var categories: [BudgetCategory]
    @Environment(AppSettings.self) private var settings

    private struct Line: Identifiable { let id = UUID(); let symbol: String; let tint: Color; let text: String }

    private var lines: [Line] {
        let s = InsightsSnapshot.build(entries: entries, bills: bills, goals: goals, accounts: accounts)
        var result: [Line] = []
        if let runway = s.runway {
            if let out = runway.runsOutOn {
                result.append(.init(symbol: "exclamationmark.triangle.fill", tint: Theme.negative,
                                    text: "Balance could run low around \(out.formatted(.dateTime.day().month(.abbreviated)))"))
            } else if let lowest = runway.lowest {
                result.append(.init(symbol: "chart.line.downtrend.xyaxis", tint: Theme.accent,
                                    text: "Lowest balance in the next 30 days: \(settings.format(lowest.balance))"))
            }
        }
        if let flagged = s.subscriptions.flagged.first {
            result.append(.init(symbol: "repeat", tint: Theme.warning,
                                text: flagged.priceIncrease != nil ? "\(flagged.name) went up in price" : "\(flagged.name) was charged twice"))
        } else if let trend = s.trendsUp.first, let name = categories.first(where: { $0.id == trend.categoryID })?.name {
            result.append(.init(symbol: "arrow.up.right", tint: Theme.warning, text: "\(name) is running higher than usual"))
        } else if let idea = s.ideas.first(where: { $0.kind == .moveLeftover }) {
            result.append(.init(symbol: "leaf", tint: Theme.positive,
                                text: "You could put \(settings.format(idea.amount)) toward \(idea.goalName ?? "savings")"))
        } else if s.subscriptions.items.count > 0 {
            result.append(.init(symbol: "repeat", tint: Theme.accent,
                                text: "Subscriptions: \(settings.format(s.subscriptions.monthlyTotal)) a month"))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Insights") {
                NavigationLink("See all") { InsightsView() }
            }
            NavigationLink { InsightsView() } label: {
                VStack(alignment: .leading, spacing: 12) {
                    let lines = lines
                    if lines.isEmpty {
                        Label("Add a few transactions and accounts to get insights.", systemImage: "sparkles")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(lines) { line in
                        HStack(spacing: 10) {
                            Image(systemName: line.symbol).foregroundStyle(line.tint).frame(width: 22)
                            Text(line.text).font(.subheadline).foregroundStyle(.primary)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .card(padding: 16)
            }
            .buttonStyle(.plain)
        }
    }
}
