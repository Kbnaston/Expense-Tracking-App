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

    // MARK: 2. Spending patterns

    struct Trend: Identifiable {
        var id: UUID { categoryID }
        var categoryID: UUID
        var spentSoFar: Decimal
        var projected: Decimal
        var usual: Decimal
        var change: Double { usual > 0 ? (projected / usual).doubleValue - 1 : 0 }
        var difference: Decimal { projected - usual }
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

    // MARK: 3. Ways to save

    /// A category with a monthly limit.
    struct BudgetInfo {
        var categoryID: UUID
        var limit: Decimal
        /// Rent, bills and the like, paid in one go, so "slow down" doesn't apply.
        var isFixed = false
    }

    /// A cost-cutting tip. Every idea is about spending less, never about moving money around.
    struct SavingsIdea: Identifiable {
        enum Kind: Equatable {
            /// At this pace, the month's spending will be more than the month's income.
            case spendingOverIncome
            /// A category has already gone past its budget.
            case overBudget
            /// A category is on pace to go over; `amount` is what's left, `perDay` what's left per remaining day.
            case slowDown
            /// A category is running well above its usual monthly amount.
            case trimCategory
            /// A subscription worth checking; `amount` is its yearly cost.
            case reviewSubscription
        }
        /// Stable identity, used to remember tips the user hid. Month-based tips come back next month;
        /// a hidden subscription stays hidden.
        var key: String
        var id: String { key }
        var kind: Kind
        var amount: Decimal
        var categoryID: UUID?
        var perDay: Decimal?
        var daysLeft: Int?
        var subscriptionName: String?
    }

    /// Projected money left at month end: this month's income minus spending at the current pace.
    /// Earliest point in the month (about a week in) at which a pace projection means anything.
    static let minimumElapsedForPace = 0.2

    /// What's left at month end if everyday spending carries on at this pace. Fixed costs (rent,
    /// bills) are paid once, so they count as they are instead of being projected across the month.
    static func projectedLeftover(incomeSoFar: Decimal, spentSoFar: Decimal, fixedSoFar: Decimal = 0,
                                  elapsedFraction: Double) -> Decimal? {
        guard incomeSoFar > 0, elapsedFraction >= minimumElapsedForPace else { return nil }
        let everyday = max(spentSoFar - fixedSoFar, 0)
        return incomeSoFar - fixedSoFar - everyday / Decimal(elapsedFraction)
    }

    /// Up to `limit` cost-cutting ideas, most urgent first. Tips whose key is in `hidden` are skipped,
    /// so the next most useful one takes their place.
    static func savingsIdeas(budgets: [BudgetInfo], spentByCategory: [UUID: Decimal], elapsedFraction: Double, daysLeft: Int,
                             leftover: Decimal?, trendsUp: [Trend], subscriptions: SubscriptionReport,
                             monthKey: String, hidden: Set<String> = [], limit: Int = 4) -> [SavingsIdea] {
        var ideas: [SavingsIdea] = []

        if let leftover, leftover <= -20 {
            ideas.append(.init(key: "income-\(monthKey)", kind: .spendingOverIncome, amount: -leftover))
        }

        // Budgets already over, biggest overspend first.
        var flaggedCategories = Set<UUID>()
        let over = budgets.compactMap { budget -> SavingsIdea? in
            let spent = spentByCategory[budget.categoryID] ?? 0
            guard budget.limit > 0, spent > budget.limit else { return nil }
            return .init(key: "over-\(budget.categoryID)-\(monthKey)", kind: .overBudget, amount: spent - budget.limit,
                         categoryID: budget.categoryID, daysLeft: daysLeft)
        }.sorted { $0.amount > $1.amount }

        // Budgets on pace to go over. Wait until a bit of the month has passed (or half the
        // budget is gone) so one big early purchase doesn't trigger a warning on day 2.
        let tight = budgets.compactMap { budget -> (idea: SavingsIdea, pace: Double)? in
            let spent = spentByCategory[budget.categoryID] ?? 0
            guard !budget.isFixed, budget.limit > 0, spent < budget.limit, daysLeft > 0, elapsedFraction > 0,
                  elapsedFraction >= 0.15 || spent >= budget.limit / 2 else { return nil }
            let projected = spent / Decimal(elapsedFraction)
            guard projected > budget.limit else { return nil }
            let remaining = budget.limit - spent
            let perDay = Decimal(Int((remaining / Decimal(daysLeft)).doubleValue * 100)) / 100
            return (.init(key: "slow-\(budget.categoryID)-\(monthKey)", kind: .slowDown, amount: remaining,
                          categoryID: budget.categoryID, perDay: perDay, daysLeft: daysLeft),
                    (projected / budget.limit).doubleValue)
        }.sorted { $0.pace > $1.pace }.map(\.idea)

        for idea in over + tight {
            ideas.append(idea)
            if let id = idea.categoryID { flaggedCategories.insert(id) }
        }

        let trims = trendsUp.filter { !flaggedCategories.contains($0.categoryID) }.map {
            SavingsIdea(key: "trim-\($0.categoryID)-\(monthKey)", kind: .trimCategory, amount: $0.difference, categoryID: $0.categoryID)
        }
        if let trim = trims.first(where: { !hidden.contains($0.key) }) { ideas.append(trim) }

        let reviews = subscriptions.items.filter { $0.yearlyCost >= 60 }.map {
            SavingsIdea(key: subscriptionTipKey($0.name), kind: .reviewSubscription, amount: $0.yearlyCost, subscriptionName: $0.name)
        }
        if let review = reviews.first(where: { !hidden.contains($0.key) }) { ideas.append(review) }

        return Array(ideas.filter { !hidden.contains($0.key) }.prefix(limit))
    }

    /// Hiding "Review Netflix" hides it for good, whether it's a bill or a charge found in transactions.
    static func subscriptionTipKey(_ name: String) -> String { "sub-\(normalize(name))" }

    /// "2026-11": month-based tips are hidden for the rest of that month only.
    static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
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
