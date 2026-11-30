import Foundation

/// Works out how to save a target amount by a date, using the user's usual month.
/// Plain calculation on the user's own entries; nothing leaves the iPhone.
enum SavingsPlanner {
    /// Categories people can usually trim without hardship. Rent, bills, groceries,
    /// transport, insurance and loans are never suggested as cuts.
    static let flexibleCategoryKeys: Set<String> = [
        "dining", "shopping", "entertainment", "personal", "travel", "gifts", "subscriptions",
    ]

    /// No single category is asked to shrink by more than this share of its usual amount.
    static let maxCutShare = Decimal(30) / 100

    struct Cut: Identifiable, Equatable {
        var id: UUID { categoryID }
        var categoryID: UUID
        var usual: Decimal
        var cut: Decimal
        var newBudget: Decimal { usual - cut }
    }

    struct Plan {
        /// What to put aside each month.
        var monthly: Decimal
        var weekly: Decimal
        var months: Int
        /// Average of the recent months that have entries.
        var usualIncome: Decimal
        var usualSpending: Decimal
        var hasHistory: Bool
        /// Suggested monthly cuts, biggest first. Empty when the plan already fits.
        var cuts: [Cut]
        /// Still missing each month even after the cuts.
        var shortBy: Decimal
        /// A later date that would fit, when the chosen one doesn't.
        var suggestedDate: Date?

        /// Money usually left over each month before saving.
        var free: Decimal { usualIncome - usualSpending }
        var hasIncome: Bool { usualIncome > 0 }
        var fits: Bool { hasHistory && shortBy == 0 }
        var totalCuts: Decimal { cuts.reduce(0) { $0 + $1.cut } }
    }

    /// - Parameters:
    ///   - history: the last few full months of entries, one array per month.
    ///   - flexibleCategories: categories that may be suggested as cuts.
    static func make(target: Decimal, saved: Decimal = 0, deadline: Date, history: [[Insights.Txn]],
                     flexibleCategories: Set<UUID>, maxCutShare: Decimal = SavingsPlanner.maxCutShare,
                     committed: Decimal = 0, income incomeOverride: Decimal? = nil,
                     now: Date = .now, calendar: Calendar = .current) -> Plan {
        let remaining = max(target - saved, 0)
        let months = GoalMath.monthsUntil(deadline, now: now, calendar: calendar)
        let monthly = roundUp(remaining / Decimal(months))
        let weekly = roundUp(monthly * 12 / 52)

        let activeMonths = history.filter { !$0.isEmpty }
        let count = Decimal(max(activeMonths.count, 1))
        let counted = activeMonths.flatMap { $0 }.filter { !$0.isExcluded }
        // Take-home pay the user typed in wins over what Pebble can see in their entries.
        let income = incomeOverride ?? counted.filter { $0.kind == .income }.reduce(Decimal.zero) { $0 + $1.amount } / count
        let spending = counted.filter { $0.kind == .expense }.reduce(Decimal.zero) { $0 + $1.amount } / count
        let usualByCategory = Insights.totalsByCategory(counted).mapValues { $0 / count }

        var plan = Plan(monthly: monthly, weekly: weekly, months: months, usualIncome: income, usualSpending: spending,
                        hasHistory: !activeMonths.isEmpty, cuts: [], shortBy: 0, suggestedDate: nil)
        guard plan.hasHistory, remaining > 0 else { return plan }

        // Without recorded income Pebble can't tell what's free, so cuts cover the whole amount.
        // `committed` is what other goals already need each month, so it isn't free for this one.
        let available = max(plan.hasIncome ? plan.free - committed : 0, 0)
        let shortfall = monthly - available
        guard shortfall > 0 else { return plan }

        let flexible = usualByCategory.filter { flexibleCategories.contains($0.key) && $0.value > 0 }
        var cuts: [UUID: Decimal] = [:]
        var left = shortfall
        // Spread the shortfall in proportion to what each category usually costs, capped per
        // category; anything a capped category can't take moves to the others on the next pass.
        // Shares are kept to whole cents: long repeating decimals lose precision (and turn into NaN)
        // when they're carried into the next pass.
        for _ in 0..<5 where left >= 0.01 {
            let open = flexible.filter { (cuts[$0.key] ?? 0) < $0.value * maxCutShare }
            let base = open.values.reduce(Decimal.zero, +)
            guard base > 0 else { break }
            var used = Decimal.zero
            for (id, usual) in open {
                let room = usual * maxCutShare - (cuts[id] ?? 0)
                let share = cents(min(room, left * usual / base))
                cuts[id, default: 0] += share
                used += share
            }
            left -= used
        }

        plan.cuts = cuts.compactMap { id, amount in
            let rounded = min(roundUp(amount), roundDown(usualByCategory[id]! * maxCutShare))
            // Cuts under $5 aren't worth the attention; they'd only crowd the list.
            return rounded >= 5 ? Cut(categoryID: id, usual: usualByCategory[id]!, cut: rounded) : nil
        }
        .sorted { $0.cut > $1.cut }
        plan.shortBy = roundUp(max(shortfall - plan.totalCuts, 0))

        if plan.shortBy > 0 {
            let canSave = available + plan.totalCuts
            if canSave > 0 {
                let needed = Int(roundUp(remaining / canSave).doubleValue)
                plan.suggestedDate = calendar.date(byAdding: .month, value: max(needed, months + 1), to: now)
            }
        }
        return plan
    }

    /// The monthly budget to set for a cut: rounded down to a tidy $5 so the saving is kept.
    static func budget(for cut: Cut) -> Decimal {
        let value = (cut.newBudget / 5).doubleValue.rounded(.down) * 5
        return Decimal(max(value, 0))
    }

    static func roundUp(_ value: Decimal) -> Decimal { rounded(value, .up) }
    static func cents(_ value: Decimal) -> Decimal {
        var input = value
        var result = Decimal()
        NSDecimalRound(&result, &input, 2, .plain)
        return result
    }
    static func roundDown(_ value: Decimal) -> Decimal { rounded(value, .down) }

    private static func rounded(_ value: Decimal, _ mode: NSDecimalNumber.RoundingMode) -> Decimal {
        var input = value
        var result = Decimal()
        NSDecimalRound(&result, &input, 0, mode)
        return result
    }
}
