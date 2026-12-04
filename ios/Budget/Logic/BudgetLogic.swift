import Foundation

enum MonthRange {
    static func interval(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 0)
    }

    /// The `count` months ending with the month containing `date`, oldest first.
    static func trailing(_ count: Int, from date: Date, calendar: Calendar = .current) -> [DateInterval] {
        (0..<count).reversed().compactMap { offset in
            calendar.date(byAdding: .month, value: -offset, to: date).map { interval(containing: $0, calendar: calendar) }
        }
    }

    /// Fraction of the month elapsed (0...1), for "on pace" hints.
    static func elapsedFraction(of interval: DateInterval, now: Date = .now) -> Double {
        guard interval.duration > 0 else { return 1 }
        return min(max(now.timeIntervalSince(interval.start) / interval.duration, 0), 1)
    }
}

enum BillSchedule {
    static func advance(_ date: Date, by frequency: BillFrequency, calendar: Calendar = .current) -> Date {
        let next: Date? = switch frequency {
        case .weekly: calendar.date(byAdding: .day, value: 7, to: date)
        case .biweekly: calendar.date(byAdding: .day, value: 14, to: date)
        case .monthly: calendar.date(byAdding: .month, value: 1, to: date)
        case .quarterly: calendar.date(byAdding: .month, value: 3, to: date)
        case .yearly: calendar.date(byAdding: .year, value: 1, to: date)
        }
        return next ?? date
    }

    /// When to remind: `daysBefore` days ahead of the due date at `hour`:00 local time.
    static func reminderDate(due: Date, daysBefore: Int, hour: Int = 9, calendar: Calendar = .current) -> Date? {
        guard daysBefore >= 0,
              let day = calendar.date(byAdding: .day, value: -daysBefore, to: calendar.startOfDay(for: due)) else { return nil }
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)
    }

    /// Normalised monthly cost, so weekly and yearly bills can be totalled together.
    static func monthlyCost(amount: Decimal, frequency: BillFrequency) -> Decimal {
        switch frequency {
        case .weekly: amount * 52 / 12
        case .biweekly: amount * 26 / 12
        case .monthly: amount
        case .quarterly: amount / 3
        case .yearly: amount / 12
        }
    }

    static func daysUntil(_ date: Date, from now: Date = .now, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }
}

enum GoalMath {
    static func progress(saved: Decimal, target: Decimal) -> Double {
        guard target > 0 else { return 0 }
        return min(max((saved / target).doubleValue, 0), 1)
    }

    /// Amount to save each month from now to hit the target by the deadline.
    static func monthlyNeeded(target: Decimal, saved: Decimal, deadline: Date?, now: Date = .now, calendar: Calendar = .current) -> Decimal? {
        guard let deadline else { return nil }
        let remaining = target - saved
        guard remaining > 0 else { return 0 }
        return remaining / Decimal(monthsUntil(deadline, now: now, calendar: calendar))
    }

    /// Whole months from today to the deadline (at least 1). Compares calendar days, so a
    /// date picked as "30 May" counts the same whatever the time of day.
    static func monthsUntil(_ deadline: Date, now: Date = .now, calendar: Calendar = .current) -> Int {
        let months = calendar.dateComponents([.month], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: deadline)).month ?? 0
        return max(months, 1)
    }
}

enum AlertRules {
    enum Level: Int, Comparable {
        case warning = 1, exceeded = 2
        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Fixed costs like rent and bills are meant to use their whole budget, so they never get
    /// budget alerts: not on Home and not as notifications.
    static func skipsBudgetAlerts(categoryKey: String?) -> Bool {
        DefaultData.fixedCostKeys.contains(categoryKey ?? "")
    }

    /// Which budget alert (if any) applies for this spend against its monthly limit.
    static func level(spent: Decimal, limit: Decimal, warningThreshold: Double) -> Level? {
        guard limit > 0 else { return nil }
        let ratio = (spent / limit).doubleValue
        if ratio >= 1 { return .exceeded }
        if ratio >= warningThreshold { return .warning }
        return nil
    }

    /// True when `minimumCount` purchases happen within `window` seconds of each other.
    static func hasRapidBurst(_ dates: [Date], window: TimeInterval = 10 * 60, minimumCount: Int = 3) -> Bool {
        guard minimumCount > 1, dates.count >= minimumCount else { return false }
        let sorted = dates.sorted()
        for start in 0...(sorted.count - minimumCount) {
            if sorted[start + minimumCount - 1].timeIntervalSince(sorted[start]) <= window { return true }
        }
        return false
    }

    /// Days on which at least `threshold` purchases were made (for purchases logged without a time).
    static let busyDayThreshold = 8

    static func busyDays(_ dates: [Date], threshold: Int = busyDayThreshold, calendar: Calendar = .current) -> [Date] {
        Dictionary(grouping: dates, by: { calendar.startOfDay(for: $0) })
            .filter { $0.value.count >= threshold }
            .keys.sorted()
    }
}

struct CategorySpend: Identifiable {
    let category: BudgetCategory?
    let amount: Decimal
    var id: String { category?.id.uuidString ?? "uncategorized" }

    /// Groups budget-counting expenses by category, largest first.
    static func group(_ entries: [LedgerEntry]) -> [CategorySpend] {
        Dictionary(grouping: entries.filter(\.countsTowardBudget), by: { $0.category?.id })
            .map { _, items in CategorySpend(category: items.first?.category, amount: items.reduce(Decimal.zero) { $0 + $1.amount }) }
            .sorted { $0.amount > $1.amount }
    }
}

struct CategoryUsage: Identifiable {
    let category: BudgetCategory
    let ratio: Double
    var id: UUID { category.id }
}
