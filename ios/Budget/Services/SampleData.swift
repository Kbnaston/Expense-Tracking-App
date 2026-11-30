import Foundation
import SwiftData

/// Realistic demo data so the app can be explored without connecting a bank.
@MainActor
enum SampleData {
    private struct Merchant {
        let category: String
        let name: String
        let range: ClosedRange<Double>
        let perMonth: Int
    }

    private static let merchants: [Merchant] = [
        .init(category: "groceries", name: "Fresh Market", range: 35...140, perMonth: 6),
        .init(category: "groceries", name: "Corner Grocer", range: 8...40, perMonth: 4),
        .init(category: "dining", name: "Blue Door Café", range: 4...12, perMonth: 9),
        .init(category: "dining", name: "Noodle House", range: 14...38, perMonth: 3),
        .init(category: "dining", name: "Slice Pizza Co.", range: 18...45, perMonth: 2),
        .init(category: "transport", name: "City Transit", range: 2.75...2.75, perMonth: 14),
        .init(category: "transport", name: "Gas & Go", range: 30...60, perMonth: 3),
        .init(category: "transport", name: "RideShare", range: 12...28, perMonth: 2),
        .init(category: "shopping", name: "Online Store", range: 15...120, perMonth: 3),
        .init(category: "shopping", name: "Home Goods Co.", range: 20...80, perMonth: 1),
        .init(category: "entertainment", name: "Cinema 8", range: 14...30, perMonth: 1),
        .init(category: "entertainment", name: "Game Shop", range: 10...60, perMonth: 1),
        .init(category: "health", name: "Pharmacy Plus", range: 8...35, perMonth: 1),
        .init(category: "personal", name: "Salon & Barber", range: 25...60, perMonth: 1),
    ]

    static func load(into context: ModelContext, currency: String) {
        DefaultData.seedIfNeeded(context)
        let categories = DefaultData.categoriesByKey(context)
        let limits: [String: Decimal] = [
            "housing": 1700, "groceries": 600, "dining": 280, "transport": 200, "utilities": 250, "shopping": 250,
            "entertainment": 120, "subscriptions": 60, "health": 100, "personal": 80,
        ]
        for (key, limit) in limits {
            if let category = categories[key], category.monthlyLimit == nil { category.monthlyLimit = limit }
        }

        let checking = Account(name: "Everyday Checking", kind: .checking, balance: .money(3482.17), currencyCode: currency, institution: "Sample Bank")
        checking.mask = "4821"
        let savings = Account(name: "High-Yield Savings", kind: .savings, balance: 12650, currencyCode: currency, institution: "Sample Bank")
        savings.mask = "9034"
        let credit = Account(name: "Rewards Card", kind: .credit, balance: .money(842.55), currencyCode: currency, institution: "Sample Card Co.")
        credit.mask = "1177"
        let wallet = Account(name: "Digital Wallet", kind: .wallet, balance: .money(126.40), currencyCode: currency, institution: "Sample Pay")
        [checking, savings, credit, wallet].forEach { context.insert($0) }
        let spendAccounts = [checking, credit, credit, wallet]

        let calendar = Calendar.current
        let now = Date.now
        func add(_ amount: Decimal, _ kind: EntryKind, _ merchant: String, _ key: String, _ date: Date, _ account: Account) {
            guard date <= now else { return }
            let entry = LedgerEntry(amount: amount, kind: kind, date: date, merchant: merchant, currencyCode: currency)
            context.insert(entry)
            entry.category = categories[key]
            entry.account = account
        }

        for monthOffset in 0..<4 {
            guard let monthStart = calendar.date(byAdding: .month, value: -monthOffset, to: MonthRange.interval(containing: now).start)
            else { continue }
            func day(_ d: Int, hour: Int = 12) -> Date {
                calendar.date(byAdding: DateComponents(day: d - 1, hour: hour, minute: Int.random(in: 0..<60)), to: monthStart) ?? monthStart
            }
            for merchant in merchants {
                for _ in 0..<merchant.perMonth {
                    add(.money(Double.random(in: merchant.range)), .expense, merchant.name, merchant.category,
                        day(Int.random(in: 1...28), hour: Int.random(in: 7...21)), spendAccounts.randomElement()!)
                }
            }
            add(1650, .expense, "Riverside Apartments", "housing", day(1, hour: 9), checking)
            add(.money(Double.random(in: 70...110)), .expense, "City Power & Light", "utilities", day(12), checking)
            add(55, .expense, "Mobile Carrier", "utilities", day(18), credit)
            add(.money(15.49), .expense, "StreamFlix", "subscriptions", day(5), credit)
            add(.money(10.99), .expense, "Tunes Premium", "subscriptions", day(9), credit)
            add(2450, .income, "Employer Payroll", "income", day(1, hour: 6), checking)
            add(2450, .income, "Employer Payroll", "income", day(15, hour: 6), checking)
            add(500, .transfer, "Transfer to Savings", "other", day(2, hour: 8), checking)
        }

        func next(day: Int) -> Date {
            let thisMonth = calendar.date(byAdding: .day, value: day - 1, to: MonthRange.interval(containing: now).start) ?? now
            return thisMonth > now ? thisMonth : calendar.date(byAdding: .month, value: 1, to: thisMonth) ?? thisMonth
        }
        let bills: [(String, Decimal, Int, BillFrequency, Bool, Bool, String)] = [
            ("Rent", 1650, 1, .monthly, false, false, "housing"),
            ("Electricity", 92, 12, .monthly, false, true, "utilities"),
            ("Phone", 55, 18, .monthly, false, true, "utilities"),
            ("StreamFlix", .money(15.49), 5, .monthly, true, true, "subscriptions"),
            ("Tunes Premium", .money(10.99), 9, .monthly, true, true, "subscriptions"),
            ("Gym Membership", 39, 22, .monthly, true, true, "health"),
            ("Car Insurance", 640, 25, .quarterly, false, false, "transport"),
        ]
        for (name, amount, dueDay, frequency, isSubscription, autopay, key) in bills {
            let bill = Bill(name: name, amount: amount, nextDueDate: next(day: dueDay), frequency: frequency,
                            isSubscription: isSubscription, isAutoPay: autopay, remindDaysBefore: 2)
            context.insert(bill)
            bill.category = categories[key]
        }

        let goals: [(String, String, String, Decimal, Int?, [Decimal])] = [
            ("Emergency Fund", "shield.lefthalf.filled", "#118896", 10000, nil, [2500, 500, 500, 500]),
            ("Trip to Japan", "airplane", "#FF9F0A", 4000, 8, [600, 300, 300]),
            ("New Laptop", "laptopcomputer", "#5E5CE6", 1800, 4, [250, 200]),
        ]
        for (name, symbol, color, target, months, deposits) in goals {
            let goal = SavingsGoal(name: name, symbol: symbol, colorHex: color, target: target,
                                   targetDate: months.flatMap { calendar.date(byAdding: .month, value: $0, to: now) })
            context.insert(goal)
            for (index, amount) in deposits.enumerated() {
                let contribution = GoalContribution(
                    amount: amount, date: calendar.date(byAdding: .month, value: -(deposits.count - 1 - index), to: now) ?? now,
                    note: index == 0 ? "Starting balance" : "Monthly deposit")
                context.insert(contribution)
                contribution.goal = goal
            }
        }

        try? context.save()
        NotificationManager.shared.rescheduleAll(context: context)
    }
}
