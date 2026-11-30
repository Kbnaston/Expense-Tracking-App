import Foundation

/// Builds a monthly budget from a few answers: income, fixed costs, how much to save,
/// and which everyday categories the user spends on. Pure and on-device.
enum BudgetPlanner {
    /// Costs that are roughly the same every month, asked about one by one.
    static let fixedKeys = DefaultData.fixedCostKeys

    /// Typical shares of everyday spending, used when there's little history.
    /// Loosely based on common household spending patterns; only the proportions matter.
    static let typicalWeights: [String: Decimal] = [
        "groceries": 24, "dining": 18, "transport": 14, "shopping": 10, "entertainment": 7,
        "health": 6, "family": 6, "travel": 6, "personal": 5, "pets": 4, "education": 4,
        "gifts": 3, "other": 4,
    ]

    /// Everyday categories most people have, picked for the user to start with.
    static let commonKeys: Set = ["groceries", "dining", "transport", "shopping", "entertainment", "other"]

    static let savingsRates: [Decimal] = [0.1, 0.2, 0.3]

    struct Input {
        var income: Decimal
        /// Fixed monthly costs by category key.
        var fixed: [String: Decimal]
        var savings: Decimal
        /// Everyday category keys to share the rest between.
        var everyday: [String]
        /// Average monthly spending by category key over recent months.
        var history: [String: Decimal] = [:]
        var daysInMonth: Int = 30
    }

    struct Cap: Identifiable, Equatable {
        let key: String
        let monthly: Decimal
        var id: String { key }
    }

    struct Plan: Equatable {
        let fixedTotal: Decimal
        let savings: Decimal
        /// Left for everyday spending after fixed costs and savings.
        let spendable: Decimal
        let caps: [Cap]
        let daysInMonth: Int
        /// How much income falls short of fixed costs plus savings (0 when it fits).
        var shortBy: Decimal { spendable < 0 ? -spendable : 0 }
        var everydayTotal: Decimal { caps.reduce(0) { $0 + $1.monthly } }
        /// About how much can go on everyday spending per day.
        var daily: Decimal { BudgetPlanner.perDay(everydayTotal, days: daysInMonth) }
        func daily(for cap: Cap) -> Decimal { BudgetPlanner.perDay(cap.monthly, days: daysInMonth) }
    }

    static func make(_ input: Input) -> Plan {
        let fixed = input.fixed.values.filter { $0 > 0 }.reduce(0, +)
        let savings = max(input.savings, 0)
        let spendable = input.income - fixed - savings
        let keys = input.everyday.filter { !fixedKeys.contains($0) }
        guard spendable > 0, !keys.isEmpty else {
            return Plan(fixedTotal: fixed, savings: savings, spendable: spendable, caps: [], daysInMonth: input.daysInMonth)
        }

        // Share by what the user actually spends, blended with typical shares so a quiet
        // category still gets something. With no history, typical shares alone.
        let typical = keys.map { typicalWeights[$0] ?? 4 }
        let typicalTotal = typical.reduce(0, +)
        let spent = keys.map { max(input.history[$0] ?? 0, 0) }
        let spentTotal = spent.reduce(0, +)
        let shares: [Decimal] = keys.indices.map { i in
            let typicalShare = typical[i] / typicalTotal
            guard spentTotal > 0 else { return typicalShare }
            return spent[i] / spentTotal * Decimal(string: "0.7")! + typicalShare * Decimal(string: "0.3")!
        }

        let caps = keys.indices.map { i in Cap(key: keys[i], monthly: roundDownToFive(spendable * shares[i])) }
            .sorted { $0.monthly > $1.monthly }
        return Plan(fixedTotal: fixed, savings: savings, spendable: spendable, caps: caps, daysInMonth: input.daysInMonth)
    }

    /// Rounds down to a multiple of 5, so caps are easy to remember and never add up to more than there is.
    static func roundDownToFive(_ value: Decimal) -> Decimal {
        max(SavingsPlanner.roundDown(value / 5) * 5, 0)
    }

    static func perDay(_ monthly: Decimal, days: Int) -> Decimal {
        guard days > 0 else { return 0 }
        var value = monthly / Decimal(days), result = Decimal()
        NSDecimalRound(&result, &value, 2, .down)
        return result
    }

    /// Average monthly amount per category key over the given months.
    static func averages(_ entries: [(key: String?, amount: Decimal)], months: Int) -> [String: Decimal] {
        guard months > 0 else { return [:] }
        var totals: [String: Decimal] = [:]
        for entry in entries { if let key = entry.key { totals[key, default: 0] += entry.amount } }
        return totals.mapValues { $0 / Decimal(months) }
    }
}
