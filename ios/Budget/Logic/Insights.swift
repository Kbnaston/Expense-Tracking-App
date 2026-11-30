import Foundation

/// On-device spending insights. Everything here is plain calculation on the
/// user's own entries: nothing leaves the iPhone, and nothing is financial advice.
enum Insights {
    // MARK: Inputs (plain values, so the logic is easy to test)

    struct Txn {
        var date: Date
        var amount: Decimal
        var kind: EntryKind
        var merchant: String
        var categoryID: UUID?
        var isExcluded = false
    }

    struct BillInfo {
        var id: UUID
        var name: String
        var amount: Decimal
        var nextDue: Date
        var frequency: BillFrequency
        var isSubscription: Bool
    }

    /// Merchant names compared loosely: "NETFLIX.COM 1234" and "Netflix" match.
    static func normalize(_ merchant: String) -> String {
        // Anything that isn't a letter becomes a space, so "netflix.com" splits into "netflix com".
        let spaced = merchant.lowercased().unicodeScalars.map { CharacterSet.letters.contains($0) ? Character($0) : " " }
        let words = String(spaced).split(separator: " ")
            .filter { !["com", "inc", "llc", "ltd", "www"].contains($0) }
        return words.joined(separator: " ")
    }

    // MARK: 1. Recurring charges and subscriptions

    /// Auto-detected subscriptions above this monthly cost are more likely rent, loans or card payments.
    static let maxDetectedSubscription: Decimal = 100

    /// True when a payment looks like one of the user's bills: same name, or the same amount (within 1%).
    static func matchesBill(merchant: String, amount: Decimal, bills: [BillInfo]) -> Bool {
        let key = normalize(merchant)
        return bills.contains { bill in
            let billKey = normalize(bill.name)
            if !key.isEmpty && (key == billKey || key.contains(billKey) || billKey.contains(key)) && !billKey.isEmpty { return true }
            return bill.amount > 0 && abs((amount - bill.amount) / bill.amount).doubleValue <= 0.01
        }
    }

    struct Recurring: Equatable {
        var name: String
        var key: String
        var kind: EntryKind
        var frequency: BillFrequency
        var lastAmount: Decimal
        var previousAmount: Decimal?
        var lastDate: Date
        var nextExpected: Date
        var count: Int
        /// Charged more than once within one cycle, e.g. twice this month for a monthly plan.
        var chargedTwiceRecently: Bool
        /// At least two charges for the exact same amount, like a subscription plan.
        /// Shops you visit regularly have varying amounts and aren't treated as subscriptions.
        var isFixedPrice = true

        var monthlyCost: Decimal { BillSchedule.monthlyCost(amount: lastAmount, frequency: frequency) }
        var yearlyCost: Decimal { monthlyCost * 12 }
        /// Rise of more than 5% from the previous charge, for fixed-price plans.
        var priceIncrease: Decimal? { isFixedPrice ? rise : nil }

        /// The same rise without the fixed-price check, for charges the user has marked as a subscription bill.
        var rise: Decimal? {
            guard let previousAmount, previousAmount > 0,
                  lastAmount > previousAmount * Decimal(string: "1.05")! else { return nil }
            return lastAmount - previousAmount
        }
    }

    /// Finds payments that repeat on a regular schedule with a similar amount.
    static func recurring(_ txns: [Txn], kind: EntryKind = .expense, now: Date = .now, calendar: Calendar = .current) -> [Recurring] {
        let groups = Dictionary(grouping: txns.filter { $0.kind == kind && !$0.isExcluded }) { normalize($0.merchant) }
        var found: [Recurring] = []
        for (key, items) in groups where !key.isEmpty && items.count >= 2 {
            let sorted = items.sorted { $0.date < $1.date }
            let gaps = zip(sorted, sorted.dropFirst()).map { calendar.dateComponents([.day], from: $0.date, to: $1.date).day ?? 0 }
            let usualGap = median(gaps.filter { $0 > 3 }.map(Double.init))
            guard let usualGap, let frequency = frequency(forGap: usualGap) else { continue }

            // Amounts must be similar (within 25% of the typical amount).
            let amounts = sorted.map { $0.amount.doubleValue }
            guard let typical = median(amounts), typical > 0,
                  amounts.filter({ abs($0 - typical) / typical <= 0.25 }).count >= max(2, amounts.count * 2 / 3) else { continue }

            // Stale: no charge for more than two cycles means it probably ended.
            let last = sorted[sorted.count - 1]
            let sinceLast = calendar.dateComponents([.day], from: last.date, to: now).day ?? 0
            guard Double(sinceLast) <= usualGap * 2 + 5 else { continue }

            let cycleStart = calendar.date(byAdding: .day, value: -Int(usualGap * 0.6), to: last.date) ?? last.date
            let inLastCycle = sorted.filter { $0.date > cycleStart }.count
            // Subscriptions charge the same price again and again: at least half of back-to-back charges match.
            let pairs = zip(amounts, amounts.dropFirst())
            let matchingPairs = pairs.filter { abs($0 - $1) / max($0, 0.01) <= 0.01 }.count
            let samePrice = matchingPairs > 0 && matchingPairs * 2 >= amounts.count - 1
            found.append(Recurring(
                name: last.merchant,
                key: key,
                kind: kind,
                frequency: frequency,
                lastAmount: last.amount,
                previousAmount: sorted.count >= 2 ? sorted[sorted.count - 2].amount : nil,
                lastDate: last.date,
                nextExpected: BillSchedule.advance(last.date, by: frequency, calendar: calendar),
                count: sorted.count,
                chargedTwiceRecently: inLastCycle >= 2,
                isFixedPrice: samePrice
            ))
        }
        return found.sorted { $0.monthlyCost > $1.monthlyCost }
    }

    static func frequency(forGap days: Double) -> BillFrequency? {
        switch days {
        case 5...9: .weekly
        case 12...16: .biweekly
        case 26...35: .monthly
        case 85...97: .quarterly
        case 350...380: .yearly
        default: nil
        }
    }

    struct SubscriptionReport {
        struct Item: Identifiable {
            var id: String { key }
            var key: String
            var name: String
            var monthlyCost: Decimal
            var yearlyCost: Decimal
            var nextDue: Date?
            var billID: UUID?
            var priceIncrease: Decimal?
            var chargedTwice: Bool
            /// Repeating charge the user hasn't added as a bill yet.
            var untracked: Bool
        }
        var items: [Item]
        var monthlyTotal: Decimal { items.reduce(0) { $0 + $1.monthlyCost } }
        var yearlyTotal: Decimal { monthlyTotal * 12 }
        var flagged: [Item] { items.filter { $0.priceIncrease != nil || $0.chargedTwice } }
    }

    /// Subscriptions from bills marked "subscription", plus repeating charges found in transactions.
    static func subscriptions(bills: [BillInfo], recurring: [Recurring]) -> SubscriptionReport {
        var items: [SubscriptionReport.Item] = []
        var used = Set<String>()
        for bill in bills where bill.isSubscription {
            let key = normalize(bill.name)
            let match = recurring.first { $0.key == key || $0.key.contains(key) || key.contains($0.key) }
            if let match { used.insert(match.key) }
            items.append(.init(key: "bill-\(bill.id)", name: bill.name,
                               monthlyCost: BillSchedule.monthlyCost(amount: bill.amount, frequency: bill.frequency),
                               yearlyCost: BillSchedule.monthlyCost(amount: bill.amount, frequency: bill.frequency) * 12,
                               nextDue: bill.nextDue, billID: bill.id, priceIncrease: match?.rise,
                               chargedTwice: match?.chargedTwiceRecently ?? false, untracked: false))
        }
        for charge in recurring where !used.contains(charge.key) {
            // Already one of your bills (maybe under another name, like a landlord's name for "Rent").
            guard !matchesBill(merchant: charge.name, amount: charge.lastAmount, bills: bills) else { continue }
            // Small, frequent repeats (a weekly coffee) aren't subscriptions; keep fixed-price monthly-or-longer plans
            // at a typical subscription price.
            guard [.monthly, .quarterly, .yearly].contains(charge.frequency), charge.isFixedPrice,
                  charge.monthlyCost <= maxDetectedSubscription else { continue }
            items.append(.init(key: "txn-\(charge.key)", name: charge.name, monthlyCost: charge.monthlyCost,
                               yearlyCost: charge.yearlyCost, nextDue: charge.nextExpected, billID: nil,
                               priceIncrease: charge.priceIncrease, chargedTwice: charge.chargedTwiceRecently, untracked: true))
        }
        return SubscriptionReport(items: items.sorted { $0.yearlyCost > $1.yearlyCost })
    }

    // MARK: 2. Cash runway

    struct Runway {
        struct Point: Identifiable { var date: Date; var balance: Decimal; var id: Date { date } }
        struct Event: Identifiable { var id = UUID(); var date: Date; var name: String; var amount: Decimal } // + in, − out
        var points: [Point]
        var events: [Event]
        var dailySpend: Decimal
        var lowest: Point? { points.min { $0.balance < $1.balance } }
        /// First day the projected balance drops below zero.
        var runsOutOn: Date? { points.first { $0.balance < 0 }?.date }
        var endBalance: Decimal? { points.last?.balance }
    }

    /// Projects your balance day by day: known bills and expected income on their dates,
    /// plus everyday spending at your recent average pace.
    static func runway(startBalance: Decimal, bills: [BillInfo], recurringIncome: [Recurring], recentTxns: [Txn],
                       days: Int = 30, now: Date = .now, calendar: Calendar = .current) -> Runway {
        let today = calendar.startOfDay(for: now)
        guard let horizon = calendar.date(byAdding: .day, value: days, to: today) else {
            return Runway(points: [], events: [], dailySpend: 0)
        }

        var events: [Runway.Event] = []
        for bill in bills {
            var due = bill.nextDue
            var guardCount = 0
            while due < horizon && guardCount < 60 {
                if due >= today { events.append(.init(date: due, name: bill.name, amount: -bill.amount)) }
                due = BillSchedule.advance(due, by: bill.frequency, calendar: calendar)
                guardCount += 1
            }
        }
        for income in recurringIncome {
            var next = income.nextExpected
            var guardCount = 0
            while next < horizon && guardCount < 60 {
                if next >= today { events.append(.init(date: next, name: income.name, amount: income.lastAmount)) }
                next = BillSchedule.advance(next, by: income.frequency, calendar: calendar)
                guardCount += 1
            }
        }

        // Everyday pace: last 30 days of spending, leaving out bills (already counted on their dates).
        let windowStart = calendar.date(byAdding: .day, value: -30, to: today) ?? today
        let everyday = recentTxns.filter {
            $0.kind == .expense && !$0.isExcluded && $0.date >= windowStart && $0.date < now
                && !matchesBill(merchant: $0.merchant, amount: $0.amount, bills: bills)
        }
        let dailySpend = everyday.reduce(Decimal.zero) { $0 + $1.amount } / 30

        // Each point is the balance at the end of that day, including that day's bills and income.
        var balance = startBalance
        var points: [Runway.Point] = [.init(date: today, balance: balance)]
        for offset in 1...days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
            let windowStart = offset == 1 ? today : day // today's remaining events land on the first step
            balance -= dailySpend
            balance += events.filter { $0.date >= windowStart && $0.date < nextDay }.reduce(Decimal.zero) { $0 + $1.amount }
            points.append(.init(date: day, balance: balance))
        }
        return Runway(points: points, events: events.sorted { $0.date < $1.date }, dailySpend: dailySpend)
    }

    // MARK: 3. Spending patterns

    struct Trend: Identifiable {
        var id: UUID { categoryID }
        var categoryID: UUID
        var spentSoFar: Decimal
        var projected: Decimal
        var usual: Decimal
        var change: Double { usual > 0 ? (projected / usual).doubleValue - 1 : 0 }
        var difference: Decimal { projected - usual }
    }

    struct Spike: Identifiable {
        var id: String { "\(merchant)-\(date.timeIntervalSince1970)" }
        var merchant: String
        var amount: Decimal
        var date: Date
        var categoryID: UUID
        var typical: Decimal
    }

    /// Compares this month's pace per category with the average of the previous `months` months.
    static func trends(thisMonth: [Txn], history: [[Txn]], elapsedFraction: Double,
                       minimumDifference: Decimal = 20) -> (up: [Trend], down: [Trend]) {
        guard elapsedFraction >= 0.2, !history.isEmpty else { return ([], []) }
        let current = totalsByCategory(thisMonth)
        let pastTotals = history.map(totalsByCategory)
        let monthsWithData = pastTotals.filter { !$0.isEmpty }.count
        guard monthsWithData > 0 else { return ([], []) }

        var usual: [UUID: Decimal] = [:]
        for month in pastTotals { for (id, amount) in month { usual[id, default: 0] += amount } }
        usual = usual.mapValues { $0 / Decimal(monthsWithData) }

        let all = Set(current.keys).union(usual.keys).map { id -> Trend in
            let spent = current[id] ?? 0
            return Trend(categoryID: id, spentSoFar: spent, projected: spent / Decimal(elapsedFraction), usual: usual[id] ?? 0)
        }
        let up = all.filter { $0.usual > 0 && $0.change >= 0.25 && $0.difference >= minimumDifference }
            .sorted { $0.difference > $1.difference }
        let down = all.filter { $0.usual > 0 && $0.change <= -0.25 && -$0.difference >= minimumDifference }
            .sorted { $0.difference < $1.difference }
        return (up, down)
    }

    /// Single purchases this month far above what you usually spend at once in that category.
    static func spikes(thisMonth: [Txn], history: [Txn], factor: Double = 3, minimum: Decimal = 50) -> [Spike] {
        let typicalByCategory = Dictionary(grouping: history.filter { $0.kind == .expense && !$0.isExcluded && $0.categoryID != nil }) { $0.categoryID! }
            .compactMapValues { items -> Decimal? in
                guard items.count >= 3, let m = median(items.map { $0.amount.doubleValue }) else { return nil }
                return Decimal(m)
            }
        return thisMonth.compactMap { txn -> Spike? in
            guard txn.kind == .expense, !txn.isExcluded, let id = txn.categoryID, let typical = typicalByCategory[id],
                  txn.amount >= minimum, txn.amount.doubleValue >= typical.doubleValue * factor else { return nil }
            return Spike(merchant: txn.merchant, amount: txn.amount, date: txn.date, categoryID: id, typical: typical)
        }
        .sorted { $0.amount > $1.amount }
    }

    // MARK: 4. Savings ideas

    struct GoalInfo {
        var id: UUID
        var name: String
        var remaining: Decimal
        var monthlyNeeded: Decimal?
        var deadline: Date?
    }

    struct SavingsIdea: Identifiable {
        enum Kind { case moveLeftover, trimCategory, reviewSubscription }
        var id = UUID()
        var kind: Kind
        var amount: Decimal
        var goalID: UUID?
        var goalName: String?
        var categoryID: UUID?
        var subscriptionName: String?
    }

    /// Projected money left at month end: this month's income minus spending at the current pace,
    /// minus anything already put into goals this month (so the same money isn't suggested twice).
    static func projectedLeftover(incomeSoFar: Decimal, spentSoFar: Decimal, elapsedFraction: Double,
                                  savedToGoalsThisMonth: Decimal = 0) -> Decimal? {
        guard incomeSoFar > 0, elapsedFraction > 0 else { return nil }
        return incomeSoFar - spentSoFar / Decimal(elapsedFraction) - savedToGoalsThisMonth
    }

    static func savingsIdeas(leftover: Decimal?, goals: [GoalInfo], trendsUp: [Trend], subscriptions: SubscriptionReport) -> [SavingsIdea] {
        var ideas: [SavingsIdea] = []
        if let leftover, leftover >= 20 {
            // Suggest half of the projected leftover, rounded down to the nearest 5, so there's still a buffer.
            let half = (leftover / 2).doubleValue
            var amount = Decimal(Int(half / 5) * 5)
            // The goal that most needs it: behind schedule first, then the nearest deadline.
            let goal = goals.filter { $0.remaining > 0 }.sorted { a, b in
                let na = a.monthlyNeeded ?? 0, nb = b.monthlyNeeded ?? 0
                if na != nb { return na > nb }
                return (a.deadline ?? .distantFuture) < (b.deadline ?? .distantFuture)
            }.first
            if let goal { amount = min(amount, goal.remaining) }
            if amount >= 5 {
                ideas.append(.init(kind: .moveLeftover, amount: amount, goalID: goal?.id, goalName: goal?.name))
            }
        }
        if let biggest = trendsUp.first {
            ideas.append(.init(kind: .trimCategory, amount: biggest.difference, categoryID: biggest.categoryID))
        }
        if let priciest = subscriptions.items.first, priciest.yearlyCost >= 60 {
            ideas.append(.init(kind: .reviewSubscription, amount: priciest.yearlyCost, subscriptionName: priciest.name))
        }
        return ideas
    }

    // MARK: Helpers

    static func totalsByCategory(_ txns: [Txn]) -> [UUID: Decimal] {
        var totals: [UUID: Decimal] = [:]
        for txn in txns where txn.kind == .expense && !txn.isExcluded {
            guard let id = txn.categoryID else { continue }
            totals[id, default: 0] += txn.amount
        }
        return totals
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}
