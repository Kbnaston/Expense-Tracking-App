import Foundation
import SwiftData

/// The short "get to know you" questions a new user answers, and the starting budget
/// Pebble builds from them. There's no account, so this is how Pebble learns enough
/// to make its numbers personal from day one.
enum PersonalSetup {
    /// Fixed monthly costs asked about, by built-in category key.
    static let fixedQuestions: [(key: String, title: String, example: String)] = [
        ("housing", "Rent or mortgage", "Your share of the home"),
        ("utilities", "Bills & utilities", "Phone, internet, power, water"),
        ("subscriptions", "Subscriptions", "Streaming, apps, gym"),
        ("insurance", "Insurance", "Health, car, home"),
        ("debt", "Loan repayments", "Student loan, car loan, cards"),
    ]

    /// Everyday categories offered, by built-in key. The first few are picked to start with.
    static let everydayKeys = ["groceries", "dining", "transport", "shopping", "entertainment", "health",
                               "personal", "education", "family", "pets", "gifts", "travel"]
    static let suggestedKeys: Set = ["groceries", "dining", "transport", "shopping", "entertainment"]

    /// How long the user wants to take to reach their goal.
    static let timeframes = [3, 6, 12, 24]

    /// Part of the everyday money left unbudgeted as a cushion for surprises.
    static let cushionShare = Decimal(10) / 100

    struct Answers: Equatable {
        var name = ""
        var income: Decimal = 0
        var fixed: [String: Decimal] = [:]
        var spendKeys: Set<String> = PersonalSetup.suggestedKeys
        var goal: SavingsCoach.GoalKind?
        var goalTarget: Decimal = 0
        var goalSaved: Decimal = 0
        var goalMonths = 12

        var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
        var hasGoal: Bool { goal != nil && goalTarget > goalSaved }
    }

    struct Plan: Equatable {
        var budget: SavingsCoach.WholeBudget
        /// Each fixed cost the user gave, by category key.
        var fixed: [String: Decimal]
        /// What the goal needs each month (0 with no goal).
        var goalMonthly: Decimal

        var fixedTotal: Decimal { budget.fixed }
        /// The goal and fixed costs leave nothing for everyday spending.
        var doesntFit: Bool { budget.income > 0 && budget.spendable <= 0 }
    }

    /// Builds the starting budget: fixed costs first, then the goal, then everyday
    /// categories shared out in typical proportions, keeping a small cushion spare.
    static func plan(_ answers: Answers, categories: [(id: UUID, key: String)], daysInMonth: Int = 30) -> Plan {
        let fixed = answers.fixed.filter { $0.value > 0 }.mapValues(SavingsPlanner.roundUp)
        let fixedTotal = fixed.values.reduce(0, +)
        let goalMonthly: Decimal = answers.hasGoal
            ? SavingsPlanner.roundUp((answers.goalTarget - answers.goalSaved) / Decimal(max(answers.goalMonths, 1)))
            : 0
        let goals = goalMonthly > 0 ? [SavingsCoach.GoalNeed(name: answers.goal?.defaultName ?? "Savings", monthly: goalMonthly, isNew: true)] : []

        let chosen = categories.filter { answers.spendKeys.contains($0.key) }
        let weights = Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, SavingsCoach.typicalShares[$0.key] ?? 4) })
        let room = answers.income - fixedTotal - goalMonthly
        let everyday = room > 0 ? SavingsCoach.split(room * (1 - cushionShare), weights: weights) : [:]
        let essentials = Set(chosen.filter { SavingsCoach.essentialKeys.contains($0.key) }.map(\.id))

        let budget = SavingsCoach.wholeBudget(income: answers.income, fixed: fixedTotal, goals: goals, everyday: everyday,
                                              essentials: essentials, daysInMonth: daysInMonth)
        return Plan(budget: budget, fixed: fixed, goalMonthly: goalMonthly)
    }

    /// Saves the answers: the user's name and pay, a monthly limit for each category, and the goal.
    @MainActor
    static func apply(_ answers: Answers, plan: Plan, context: ModelContext, settings: AppSettings, now: Date = .now) {
        settings.userName = answers.trimmedName
        if answers.income > 0 { settings.monthlyIncome = answers.income }

        DefaultData.seedIfNeeded(context)
        let categories = (try? context.fetch(FetchDescriptor<BudgetCategory>())) ?? []
        let askedAbout = Set(fixedQuestions.map(\.key)).union(everydayKeys)
        for category in categories {
            // Only the categories the questions covered; the user's own categories are left alone.
            guard let key = category.key, askedAbout.contains(key) else { continue }
            if let amount = plan.fixed[key] {
                category.monthlyLimit = amount
            } else if let line = plan.budget.lines.first(where: { $0.categoryID == category.id }) {
                category.monthlyLimit = line.cap
            } else if answers.income > 0 || fixedQuestions.contains(where: { $0.key == key }) {
                // A fixed cost left at 0 is cleared. Without pay there's nothing to share out,
                // so everyday limits are left as they were.
                category.monthlyLimit = nil
            }
        }

        if answers.hasGoal, let kind = answers.goal {
            let deadline = Calendar.current.date(byAdding: .month, value: answers.goalMonths, to: now)
            let goal = SavingsGoal(name: kind.defaultName, symbol: kind.symbol, colorHex: settings.accentTheme.hex,
                                   target: answers.goalTarget, targetDate: deadline)
            context.insert(goal)
            if answers.goalSaved > 0 {
                let initial = GoalContribution(amount: answers.goalSaved, date: now, note: "Already saved")
                context.insert(initial)
                initial.goal = goal
            }
        }
        try? context.save()
    }
}
