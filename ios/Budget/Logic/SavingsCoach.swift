import Foundation

/// Turns a savings goal and the user's own numbers into a personal, step-by-step plan:
/// how much to move each payday, where to spend less (with their real spending and a tip),
/// and monthly milestones. Pure and on-device.
enum SavingsCoach {
    // MARK: Answers

    enum GoalKind: String, CaseIterable, Identifiable, Codable {
        case trip, gadget, emergency, car, home, other
        var id: String { rawValue }

        var label: String {
            switch self {
            case .trip: "A trip"
            case .gadget: "A new gadget"
            case .emergency: "Emergency fund"
            case .car: "A car"
            case .home: "A home"
            case .other: "Something else"
            }
        }

        var symbol: String {
            switch self {
            case .trip: "airplane"
            case .gadget: "laptopcomputer"
            case .emergency: "shield.lefthalf.filled"
            case .car: "car.fill"
            case .home: "house.fill"
            case .other: "star.fill"
            }
        }

        /// Name used if the user doesn't type one.
        var defaultName: String {
            switch self {
            case .trip: "Trip"
            case .gadget: "New gadget"
            case .emergency: "Emergency fund"
            case .car: "Car"
            case .home: "Home deposit"
            case .other: "Savings"
            }
        }
    }

    enum PayFrequency: String, CaseIterable, Identifiable, Codable {
        case weekly, fortnightly, monthly
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var perYear: Decimal {
            switch self {
            case .weekly: 52
            case .fortnightly: 26
            case .monthly: 12
            }
        }
        var everyPayday: String {
            switch self {
            case .weekly: "every week on payday"
            case .fortnightly: "every second week on payday"
            case .monthly: "every month on payday"
            }
        }
    }

    /// How hard the user wants to push: the most any one category is asked to shrink.
    enum Pace: String, CaseIterable, Identifiable, Codable {
        case gentle, steady, ambitious
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var maxCut: Decimal {
            switch self {
            case .gentle: Decimal(15) / 100
            case .steady: Decimal(30) / 100
            case .ambitious: Decimal(45) / 100
            }
        }
        var detail: String {
            switch self {
            case .gentle: "Small changes. Nothing is cut by more than 15%."
            case .steady: "A balanced push. Nothing is cut by more than 30%."
            case .ambitious: "Bigger changes to get there sooner. Up to 45%."
            }
        }
    }

    struct CategoryInfo: Equatable {
        var id: UUID
        var key: String?
        var name: String
    }

    struct Subscription: Equatable {
        var name: String
        var monthly: Decimal
    }

    struct Answers {
        var kind: GoalKind
        var name: String
        var target: Decimal
        var alreadySaved: Decimal = 0
        var deadline: Date
        var frequency: PayFrequency = .monthly
        /// Day of the month pay usually arrives, if Pebble could tell.
        var payday: Int?
        var pace: Pace = .steady
        /// Categories the user is happy to spend less on.
        var cutCategories: [CategoryInfo] = []
        /// The account to save into, if the user has a savings account.
        var savingsAccount: String?
        var subscriptions: [Subscription] = []
        /// What the user's other goals need each month.
        var otherGoalsMonthly: Decimal = 0
        /// Take-home pay per month as the user entered it; nil uses their recorded income.
        var monthlyIncome: Decimal?
    }

    // MARK: Plan

    struct Step: Codable, Equatable, Identifiable {
        var id: String
        var symbol: String
        var title: String
        var detail: String
        var done = false
    }

    struct Milestone: Equatable, Identifiable {
        var date: Date
        var amount: Decimal
        var id: Date { date }
    }

    struct Plan {
        var basis: SavingsPlanner.Plan
        var perPayday: Decimal
        var steps: [Step]
        var milestones: [Milestone]
        var monthly: Decimal { basis.monthly }
        var months: Int { basis.months }
    }

    /// Plain "$1,234" formatting, used when no currency formatter is passed in.
    static let plainMoney: (Decimal) -> String = { "$" + $0.formatted(.number.precision(.fractionLength(0...2))) }

    static func make(_ answers: Answers, history: [[Insights.Txn]], money: @escaping (Decimal) -> String = plainMoney,
                     now: Date = .now, calendar: Calendar = .current) -> Plan {
        let basis = SavingsPlanner.make(
            target: answers.target, saved: answers.alreadySaved, deadline: answers.deadline, history: history,
            flexibleCategories: Set(answers.cutCategories.map(\.id)), maxCutShare: answers.pace.maxCut,
            committed: answers.otherGoalsMonthly, income: answers.monthlyIncome, now: now, calendar: calendar)
        let perPayday = SavingsPlanner.roundUp(basis.monthly * 12 / answers.frequency.perYear)
        return Plan(basis: basis, perPayday: perPayday,
                    steps: steps(answers, basis: basis, perPayday: perPayday, money: money),
                    milestones: milestones(answers, monthly: basis.monthly, months: basis.months, now: now, calendar: calendar))
    }

    /// A practical tip for spending less in a category, by its built-in key.
    static func tip(for key: String?) -> String {
        switch key {
        case "dining": "Cook at home two more nights a week and bring lunch a few times."
        case "shopping": "Wait 48 hours before buying anything you don't need today."
        case "entertainment": "Swap one paid outing a week for something free."
        case "personal": "Leave a little more time between salon or beauty visits."
        case "travel": "Choose off-peak dates and book further ahead."
        case "gifts": "Set a price limit for each gift before you shop."
        case "subscriptions": "Pause anything you haven't used in the last month."
        case "groceries": "Plan the week's meals and shop with a list."
        case "transport": "Walk or take public transport for short trips."
        default: "Check this category in Pebble once a week."
        }
    }

    static func steps(_ a: Answers, basis: SavingsPlanner.Plan, perPayday: Decimal,
                      money: (Decimal) -> String = plainMoney) -> [Step] {
        var steps: [Step] = []

        if let account = a.savingsAccount {
            steps.append(.init(id: "home", symbol: "building.columns.fill", title: "Keep it in \(account)",
                               detail: "Saving into a separate account means the money for \(a.name) doesn't get spent by accident."))
        } else {
            steps.append(.init(id: "home", symbol: "building.columns.fill", title: "Open a separate savings account",
                               detail: "A savings account or a savings pot in your banking app, just for \(a.name). Money you can't see is money you don't spend."))
        }

        if a.alreadySaved > 0 {
            steps.append(.init(id: "start", symbol: "arrow.right.circle.fill", title: "Move the \(money(a.alreadySaved)) you've already saved",
                               detail: "Put it in the same place, so everything for \(a.name) is together. Pebble has counted it already."))
        }

        var when = a.frequency.everyPayday
        if a.frequency == .monthly, let day = a.payday { when = "on the \(ordinal(day)) of each month" }
        steps.append(.init(id: "transfer", symbol: "calendar.badge.clock", title: "Move \(money(perPayday)) \(when)",
                           detail: "Set up an automatic transfer in your banking app for payday, so you save before you start spending."))

        for cut in basis.cuts {
            guard let category = a.cutCategories.first(where: { $0.id == cut.categoryID }) else { continue }
            let budget = SavingsPlanner.budget(for: cut)
            let weekly = SavingsPlanner.roundDown(budget * 12 / 52)
            steps.append(.init(id: "cut-\(category.key ?? category.id.uuidString)", symbol: "scissors",
                               title: "Spend up to \(money(budget)) a month on \(category.name)",
                               detail: "You usually spend \(money(SavingsPlanner.roundUp(cut.usual))). That's about \(money(weekly)) a week. \(tip(for: category.key))"))
        }

        let pickedSubscriptions = a.cutCategories.contains { $0.key == "subscriptions" }
        if pickedSubscriptions, !a.subscriptions.isEmpty {
            let total = a.subscriptions.reduce(Decimal.zero) { $0 + $1.monthly }
            let names = a.subscriptions.prefix(3).map(\.name).joined(separator: ", ")
            steps.append(.init(id: "subscriptions", symbol: "repeat", title: "Review your subscriptions",
                               detail: "\(names) cost \(money(SavingsPlanner.roundUp(total))) a month together. Cancel any you'd miss least."))
        }

        if basis.shortBy > 0 {
            var detail = "Even with these changes you'd be about \(money(basis.shortBy)) short each month."
            if let date = basis.suggestedDate {
                detail += " Moving the date to \(date.formatted(.dateTime.month(.wide).year())) would make it fit, or look for extra income."
            }
            steps.append(.init(id: "gap", symbol: "exclamationmark.triangle.fill", title: "Close the gap", detail: detail))
        }

        steps.append(.init(id: "windfalls", symbol: "gift.fill", title: "Put windfalls straight in",
                           detail: "Refunds, bonuses and cash gifts go straight to \(a.name). They make the biggest difference."))
        steps.append(.init(id: "checkin", symbol: "checkmark.circle.fill", title: "Check in once a month",
                           detail: "Add each transfer in Pebble. It shows whether you're on track and how much to catch up if you fall behind."))
        return steps
    }

    /// Where the total should be at the end of each month, up to the target.
    static func milestones(_ a: Answers, monthly: Decimal, months: Int, now: Date, calendar: Calendar = .current) -> [Milestone] {
        guard months > 0 else { return [] }
        let all = (1...months).compactMap { i -> Milestone? in
            guard let date = calendar.date(byAdding: .month, value: i, to: now) else { return nil }
            return Milestone(date: date, amount: min(a.alreadySaved + monthly * Decimal(i), a.target))
        }
        guard all.count > 6 else { return all }
        // Long plans: a handful of evenly spaced checkpoints, always ending at the target.
        let stride = Double(all.count) / 5
        var picked = (1...4).map { all[Int((Double($0) * stride).rounded(.down)) - 1] }
        picked.append(all[all.count - 1])
        return picked
    }

    /// Where the user should be by now, from the plan's start.
    static func expected(startSaved: Decimal, monthly: Decimal, target: Decimal, start: Date, now: Date = .now,
                         calendar: Calendar = .current) -> Decimal {
        let months = max(calendar.dateComponents([.month], from: start, to: now).month ?? 0, 0)
        return min(startSaved + monthly * Decimal(months), target)
    }

    /// The day of the month income most often arrives, if there's a clear pattern.
    static func usualPayday(_ incomeDates: [Date], calendar: Calendar = .current) -> Int? {
        let days = incomeDates.map { calendar.component(.day, from: $0) }
        guard days.count >= 2 else { return nil }
        let counts = Dictionary(grouping: days, by: { $0 }).mapValues(\.count)
        guard let best = counts.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }), best.value >= 2 else { return nil }
        return best.key
    }

    /// A suggested emergency fund: three months of usual spending, rounded up to the next 100.
    static func emergencyTarget(usualSpending: Decimal) -> Decimal {
        guard usualSpending > 0 else { return 0 }
        return SavingsPlanner.roundUp(usualSpending * 3 / 100) * 100
    }

    static func ordinal(_ day: Int) -> String {
        let suffix: String
        switch day % 100 {
        case 11, 12, 13: suffix = "th"
        default:
            switch day % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        return "\(day)\(suffix)"
    }
}

// MARK: - Whole monthly budget

extension SavingsCoach {
    /// What one goal needs each month.
    struct GoalNeed: Equatable, Identifiable {
        var name: String
        var monthly: Decimal
        var isNew = false
        var id: String { name + (isNew ? "-new" : "") }
    }

    /// A category's monthly limit in the whole budget.
    struct BudgetLine: Equatable, Identifiable {
        var categoryID: UUID
        var cap: Decimal
        var usual: Decimal
        var id: UUID { categoryID }
    }

    struct WholeBudget: Equatable {
        var income: Decimal
        var fixed: Decimal
        var goals: [GoalNeed]
        var lines: [BudgetLine]
        var daysInMonth: Int
        /// What essentials like groceries and transport usually cost each month.
        var essentialsUsual: Decimal = 0

        var goalsTotal: Decimal { goals.reduce(0) { $0 + $1.monthly } }
        /// What's left for everyday spending after fixed costs and every goal.
        var spendable: Decimal { income - fixed - goalsTotal }
        var everydayTotal: Decimal { lines.reduce(0) { $0 + $1.cap } }
        /// Spare money each month after the everyday limits (a cushion).
        var spare: Decimal { max(spendable - everydayTotal, 0) }
        /// How much the goals and fixed costs come to more than income.
        var shortBy: Decimal { spendable < 0 ? -spendable : 0 }
        var daily: Decimal { perDay(everydayTotal) }
        /// True when there isn't even enough left for the essentials, so the goals need more time.
        var essentialsDontFit: Bool { shortBy > 0 || spendable < essentialsUsual }
        /// True when everyday limits had to be set below what the user usually spends.
        var isTight: Bool { lines.contains { $0.cap < $0.usual.rounded5Down } }

        func perDay(_ monthly: Decimal) -> Decimal {
            guard daysInMonth > 0 else { return 0 }
            var value = monthly / Decimal(daysInMonth), result = Decimal()
            NSDecimalRound(&result, &value, 2, .down)
            return result
        }
    }

    /// Fits fixed costs, every goal and everyday spending into the user's usual income.
    /// Everyday categories keep what they usually cost (or the lower limit from this plan's
    /// cuts); if that doesn't fit, they all shrink by the same share.
    /// - Parameters:
    ///   - everyday: usual monthly spending per everyday category.
    ///   - targets: lower limits from this plan's cuts, which replace the usual amount.
    ///   - essentials: categories like groceries and transport, trimmed only after the extras.
    static func wholeBudget(income: Decimal, fixed: Decimal, goals: [GoalNeed], everyday: [UUID: Decimal],
                            targets: [UUID: Decimal] = [:], essentials: Set<UUID> = [], daysInMonth: Int = 30) -> WholeBudget {
        var budget = WholeBudget(income: income, fixed: fixed, goals: goals, lines: [], daysInMonth: daysInMonth)
        let wanted = everyday.filter { $0.value > 0 }.reduce(into: [UUID: Decimal]()) { result, item in
            result[item.key] = min(targets[item.key] ?? item.value, item.value)
        }
        let essentialTotal = wanted.filter { essentials.contains($0.key) }.values.reduce(0, +)
        let extrasTotal = wanted.filter { !essentials.contains($0.key) }.values.reduce(0, +)
        budget.essentialsUsual = essentialTotal
        let room = budget.spendable
        guard room > 0, essentialTotal + extrasTotal > 0 else { return budget }

        // Extras shrink first; essentials only once the extras are gone.
        let extrasScale: Decimal, essentialScale: Decimal
        if room >= essentialTotal + extrasTotal {
            (essentialScale, extrasScale) = (1, 1)
        } else if room >= essentialTotal {
            (essentialScale, extrasScale) = (1, extrasTotal > 0 ? (room - essentialTotal) / extrasTotal : 0)
        } else {
            (essentialScale, extrasScale) = (room / essentialTotal, 0)
        }
        budget.lines = wanted.compactMap { id, amount in
            // To the cent first, so 99.999… (from dividing) doesn't round down to 95.
            let cap = SavingsPlanner.cents(amount * (essentials.contains(id) ? essentialScale : extrasScale)).tidyDown
            return cap >= 1 ? BudgetLine(categoryID: id, cap: cap, usual: everyday[id] ?? amount) : nil
        }
        .sorted { $0.cap > $1.cap }
        return budget
    }

    /// Typical shares of everyday spending, used to split the money when there's no spending history yet.
    static let typicalShares: [String: Decimal] = [
        "groceries": 24, "dining": 18, "transport": 14, "shopping": 10, "entertainment": 7,
        "health": 6, "personal": 5, "other": 4,
    ]

    /// Shares `amount` between categories in proportion to `weights`, rounded down to fives.
    static func split(_ amount: Decimal, weights: [UUID: Decimal]) -> [UUID: Decimal] {
        let total = weights.values.reduce(0, +)
        guard amount > 0, total > 0 else { return [:] }
        return weights.mapValues { SavingsPlanner.cents(amount * $0 / total) }
    }

    /// Everyday categories trimmed last when money is tight.
    static let essentialKeys: Set = ["groceries", "transport", "health", "family", "pets", "education"]
}

private extension Decimal {
    /// Rounded down to a multiple of 5, so limits are easy to remember and never add up to more than there is.
    var rounded5Down: Decimal { SavingsPlanner.roundDown(self / 5) * 5 }
    /// Fives for amounts of 100 or more, whole dollars below that, so small budgets aren't rounded away.
    var tidyDown: Decimal { self >= 100 ? rounded5Down : SavingsPlanner.roundDown(self) }
}

/// The plan saved with a goal: the steps (with their ticks) and what it was based on.
struct StoredSavingsPlan: Codable, Equatable {
    var monthly: Decimal
    var perPayday: Decimal
    var frequency: SavingsCoach.PayFrequency
    var startSaved: Decimal
    var start: Date
    var steps: [SavingsCoach.Step]

    var nextStep: SavingsCoach.Step? { steps.first { !$0.done } }
    var doneCount: Int { steps.filter(\.done).count }
}
