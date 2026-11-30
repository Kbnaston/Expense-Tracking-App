import Foundation

/// Spending habits: month and year recaps, a day-by-day calendar with no-spend days,
/// and the small, frequent purchases that add up. Plain calculation on the user's own
/// entries; nothing leaves the iPhone.
enum Habits {
    typealias Txn = Insights.Txn

    private static func isSpending(_ txn: Txn) -> Bool { txn.kind == .expense && !txn.isExcluded }

    // MARK: Review (a month or a year)

    struct CategoryTotal: Identifiable, Equatable {
        var id: UUID?
        var amount: Decimal
    }

    struct Place: Identifiable, Equatable {
        var id: String { key }
        var key: String
        var name: String
        var count: Int
        var total: Decimal
    }

    struct Review {
        var interval: DateInterval
        var spent: Decimal
        var income: Decimal
        /// Spending in the period before, if there was any.
        var previousSpent: Decimal?
        var topCategories: [CategoryTotal]
        /// The category that grew the most compared with the period before.
        var biggestRise: CategoryTotal?
        var budgetsKept: Int
        var budgetsTotal: Int
        var noSpendDays: Int
        var topPlace: Place?

        var saved: Decimal { income - spent }
        /// +0.12 means 12% more than the period before.
        var change: Double? {
            guard let previousSpent, previousSpent > 0 else { return nil }
            return (spent / previousSpent).doubleValue - 1
        }
    }

    /// A recap of `interval`. Returns nil when nothing was spent in it.
    /// - Parameters:
    ///   - budgets: monthly limits, checked only when the period is a single month.
    static func review(_ txns: [Txn], interval: DateInterval, previous: DateInterval?, budgets: [Insights.BudgetInfo] = [],
                       isMonth: Bool = true, now: Date = .now, calendar: Calendar = .current) -> Review? {
        let inPeriod = txns.filter { $0.date >= interval.start && $0.date < interval.end && !$0.isExcluded }
        let spending = inPeriod.filter(isSpending)
        guard !spending.isEmpty else { return nil }

        let spent = spending.reduce(Decimal.zero) { $0 + $1.amount }
        let income = inPeriod.filter { $0.kind == .income }.reduce(Decimal.zero) { $0 + $1.amount }
        let byCategory = Insights.totalsByCategory(inPeriod)
        // Ties are broken by id so the order doesn't jump around between refreshes.
        let top = byCategory.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.uuidString < $1.key.uuidString }
            .prefix(3).map { CategoryTotal(id: $0.key, amount: $0.value) }

        var previousSpent: Decimal?
        var rise: CategoryTotal?
        if let previous {
            let before = txns.filter { $0.date >= previous.start && $0.date < previous.end }
            let beforeSpending = before.filter(isSpending)
            if !beforeSpending.isEmpty {
                previousSpent = beforeSpending.reduce(Decimal.zero) { $0 + $1.amount }
                let beforeByCategory = Insights.totalsByCategory(before)
                rise = byCategory.map { CategoryTotal(id: $0.key, amount: $0.value - (beforeByCategory[$0.key] ?? 0)) }
                    .filter { $0.amount >= 20 }
                    .max { $0.amount < $1.amount }
            }
        }

        var kept = 0, total = 0
        if isMonth {
            for budget in budgets where budget.limit > 0 {
                total += 1
                if (byCategory[budget.categoryID] ?? 0) <= budget.limit { kept += 1 }
            }
        }

        let days = Self.days(in: interval, txns: txns, now: now, calendar: calendar)
        let noSpend = noSpendSummary(days, trackingSince: firstEntryDay(txns, calendar: calendar))

        return Review(interval: interval, spent: spent, income: income, previousSpent: previousSpent,
                      topCategories: top, biggestRise: rise, budgetsKept: kept, budgetsTotal: total,
                      noSpendDays: noSpend.count, topPlace: places(spending).first)
    }

    // MARK: Calendar and no-spend days

    struct Day: Identifiable, Equatable {
        var id: Date { date }
        var date: Date
        var spent: Decimal
        var purchases: Int
    }

    /// Every day of `interval` up to today, with what was spent.
    static func days(in interval: DateInterval, txns: [Txn], now: Date = .now, calendar: Calendar = .current) -> [Day] {
        var totals: [Date: (Decimal, Int)] = [:]
        for txn in txns where isSpending(txn) && txn.date >= interval.start && txn.date < interval.end {
            let day = calendar.startOfDay(for: txn.date)
            let current = totals[day] ?? (0, 0)
            totals[day] = (current.0 + txn.amount, current.1 + 1)
        }
        var result: [Day] = []
        var day = calendar.startOfDay(for: interval.start)
        let last = min(interval.end, calendar.startOfDay(for: now).addingTimeInterval(1))
        while day < last {
            let total = totals[day] ?? (0, 0)
            result.append(Day(date: day, spent: total.0, purchases: total.1))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    struct NoSpend: Equatable {
        var count: Int
        /// No-spend days in a row up to the latest day shown.
        var current: Int
        var best: Int
    }

    /// Counts no-spend days, ignoring days before the user started tracking
    /// (an empty week before your first entry isn't a win).
    static func noSpendSummary(_ days: [Day], trackingSince: Date?) -> NoSpend {
        guard let start = trackingSince else { return NoSpend(count: 0, current: 0, best: 0) }
        var count = 0, run = 0, best = 0
        for day in days where day.date >= start {
            if day.spent == 0 {
                count += 1
                run += 1
                best = max(best, run)
            } else {
                run = 0
            }
        }
        return NoSpend(count: count, current: run, best: best)
    }

    static func firstEntryDay(_ txns: [Txn], calendar: Calendar = .current) -> Date? {
        txns.map(\.date).min().map(calendar.startOfDay)
    }

    /// Shade for each day: 0 for no spending, then 1–4 by quarter among the days you did spend,
    /// so one rent payment doesn't make every other day look pale.
    static func intensity(_ days: [Day]) -> [Date: Int] {
        let amounts = days.map(\.spent).filter { $0 > 0 }.sorted()
        guard !amounts.isEmpty else { return Dictionary(uniqueKeysWithValues: days.map { ($0.date, 0) }) }
        func cut(_ fraction: Double) -> Decimal { amounts[min(Int(Double(amounts.count - 1) * fraction), amounts.count - 1)] }
        let q1 = cut(0.25), q2 = cut(0.5), q3 = cut(0.75)
        return Dictionary(uniqueKeysWithValues: days.map { day in
            let level: Int
            switch day.spent {
            case 0: level = 0
            case ...q1: level = 1
            case ...q2: level = 2
            case ...q3: level = 3
            default: level = 4
            }
            return (day.date, level)
        })
    }

    // MARK: Little habits

    struct SmallPurchases: Equatable {
        var count: Int
        var total: Decimal
        /// What the same habit costs over a year.
        var perYear: Decimal
    }

    /// Purchases under `threshold` in the last `window` days.
    static func smallPurchases(_ txns: [Txn], threshold: Decimal = 10, window: Int = 30,
                               now: Date = .now, calendar: Calendar = .current) -> SmallPurchases? {
        let start = calendar.date(byAdding: .day, value: -window, to: calendar.startOfDay(for: now)) ?? now
        let small = txns.filter { isSpending($0) && $0.date >= start && $0.date <= now && $0.amount < threshold }
        guard small.count >= 3 else { return nil }
        let total = small.reduce(Decimal.zero) { $0 + $1.amount }
        let perYear = SavingsPlanner.roundDown(total * 365 / Decimal(window))
        return SmallPurchases(count: small.count, total: total, perYear: perYear)
    }

    /// Places you buy from most often, grouped by a cleaned-up name.
    static func places(_ txns: [Txn]) -> [Place] {
        let groups = Dictionary(grouping: txns.filter(isSpending)) { Insights.normalize($0.merchant) }
        return groups.compactMap { key, items -> Place? in
            guard !key.isEmpty, let latest = items.max(by: { $0.date < $1.date }) else { return nil }
            return Place(key: key, name: latest.merchant, count: items.count, total: items.reduce(0) { $0 + $1.amount })
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.total > $1.total }
    }

    /// The places visited at least `minimum` times in the last `window` days.
    static func frequentPlaces(_ txns: [Txn], window: Int = 30, minimum: Int = 3, limit: Int = 3,
                               now: Date = .now, calendar: Calendar = .current) -> [Place] {
        let start = calendar.date(byAdding: .day, value: -window, to: calendar.startOfDay(for: now)) ?? now
        return Array(places(txns.filter { $0.date >= start && $0.date <= now }).filter { $0.count >= minimum }.prefix(limit))
    }

    struct WeekPattern: Equatable {
        var weekdayAverage: Decimal
        var weekendAverage: Decimal
        /// 1.8 means you spend 1.8× as much on a weekend day as on a weekday.
        var ratio: Double? { weekdayAverage > 0 ? (weekendAverage / weekdayAverage).doubleValue : nil }
    }

    /// Average everyday spending per weekday and per weekend day over the last `weeks` weeks.
    /// Bills are left out: rent landing on a Monday says nothing about your habits.
    static func weekPattern(_ txns: [Txn], bills: [Insights.BillInfo], weeks: Int = 8,
                            now: Date = .now, calendar: Calendar = .current) -> WeekPattern? {
        let end = calendar.startOfDay(for: now) // whole days only; today isn't over yet
        guard let start = calendar.date(byAdding: .day, value: -weeks * 7, to: end) else { return nil }
        let from = max(start, firstEntryDay(txns, calendar: calendar) ?? end)
        let everyday = txns.filter {
            isSpending($0) && $0.date >= from && $0.date < end && !Insights.matchesBill(merchant: $0.merchant, amount: $0.amount, bills: bills)
        }
        let days = Self.days(in: DateInterval(start: from, end: end), txns: everyday, now: end.addingTimeInterval(-1), calendar: calendar)
        let weekend = days.filter { calendar.isDateInWeekend($0.date) }
        let weekday = days.filter { !calendar.isDateInWeekend($0.date) }
        guard weekend.count >= 4, weekday.count >= 10 else { return nil }
        func average(_ list: [Day]) -> Decimal { list.reduce(Decimal.zero) { $0 + $1.spent } / Decimal(list.count) }
        return WeekPattern(weekdayAverage: average(weekday), weekendAverage: average(weekend))
    }
}
