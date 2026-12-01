import Foundation
import SwiftData
import SwiftUI

// MARK: - Enums (stored as raw strings so SwiftData predicates stay simple)

enum AccountKind: String, Codable, CaseIterable, Identifiable {
    case checking, savings, credit, wallet, cash, investment, loan, other

    /// Money you can spend now: bank, savings, e-wallet and cash. Not cards, loans or investments.
    var isSpendable: Bool { [.checking, .savings, .wallet, .cash].contains(self) }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .checking: "Checking"
        case .savings: "Savings"
        case .credit: "Credit Card"
        case .wallet: "E-Wallet"
        case .cash: "Cash"
        case .investment: "Investment"
        case .loan: "Loan"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .checking: "building.columns.fill"
        case .savings: "banknote.fill"
        case .credit: "creditcard.fill"
        case .wallet: "wallet.pass.fill"
        case .cash: "dollarsign.circle.fill"
        case .investment: "chart.line.uptrend.xyaxis"
        case .loan: "doc.text.fill"
        case .other: "square.stack.fill"
        }
    }

    /// Balances on these accounts are money owed.
    var isLiability: Bool { self == .credit || self == .loan }
}

enum EntryKind: String, Codable, CaseIterable, Identifiable {
    case expense, income, transfer
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum BillFrequency: String, Codable, CaseIterable, Identifiable {
    case weekly, biweekly, monthly, quarterly, yearly
    var id: String { rawValue }

    var label: String {
        switch self {
        case .weekly: "Weekly"
        case .biweekly: "Every 2 weeks"
        case .monthly: "Monthly"
        case .quarterly: "Quarterly"
        case .yearly: "Yearly"
        }
    }
}

// MARK: - Models

@Model
final class Account {
    @Attribute(.unique) var id: UUID
    var name: String
    var institution: String?
    var kindRaw: String
    var balance: Decimal
    var currencyCode: String
    /// Last digits of the card or account number, shown as "••1234". Optional.
    var mask: String?
    var createdAt: Date
    /// The account's own colour, chosen by the user. Nil picks one from the palette.
    var colorHex: String?

    @Relationship(deleteRule: .cascade, inverse: \LedgerEntry.account)
    var entries: [LedgerEntry] = []

    /// Bills set to be taken from this account automatically on their due date.
    @Relationship(deleteRule: .nullify, inverse: \Bill.payFrom)
    var autopayBills: [Bill] = []

    init(name: String, kind: AccountKind, balance: Decimal = 0, currencyCode: String, institution: String? = nil) {
        self.id = UUID()
        self.name = name
        self.kindRaw = kind.rawValue
        self.balance = balance
        self.currencyCode = currencyCode
        self.institution = institution
        self.createdAt = .now
    }

    var kind: AccountKind {
        get { AccountKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    /// Positive for assets, negative for debts.
    var netValue: Decimal { kind.isLiability ? -balance : balance }

    /// The colour this account is shown in: the user's choice, or a steady pick from the palette.
    var color: Color { Color(hex: colorHex ?? AccountStyle.defaultHex(for: id)) }

    /// Up to two letters from the bank (or account) name, for its badge: "DBS", "OCBC" → "OC", "Chase" → "C".
    var monogram: String { AccountStyle.monogram(institution: institution, name: name) }

    var displayName: String {
        if let mask, !mask.isEmpty { return "\(name) ••\(mask)" }
        return name
    }
}

@Model
final class BudgetCategory {
    @Attribute(.unique) var id: UUID
    /// Stable key for built-in categories ("dining", "groceries", ...), used to seed the default categories.
    var key: String?
    var name: String
    var symbol: String
    var colorHex: String
    /// Monthly spending cap. `nil` means no budget is set.
    var monthlyLimit: Decimal?
    var isIncome: Bool
    var sortOrder: Int

    @Relationship(deleteRule: .nullify, inverse: \LedgerEntry.category)
    var entries: [LedgerEntry] = []

    @Relationship(deleteRule: .nullify, inverse: \Bill.category)
    var bills: [Bill] = []

    init(name: String, symbol: String, colorHex: String, monthlyLimit: Decimal? = nil, isIncome: Bool = false, sortOrder: Int = 0, key: String? = nil) {
        self.id = UUID()
        self.name = name
        self.symbol = symbol
        self.colorHex = colorHex
        self.monthlyLimit = monthlyLimit
        self.isIncome = isIncome
        self.sortOrder = sortOrder
        self.key = key
    }

    func spent(in interval: DateInterval) -> Decimal {
        entries.reduce(Decimal.zero) { total, entry in
            entry.countsTowardBudget && entry.date >= interval.start && entry.date < interval.end ? total + entry.amount : total
        }
    }
}

@Model
final class LedgerEntry {
    @Attribute(.unique) var id: UUID
    /// Always positive; `kind` says which way the money moved.
    var amount: Decimal
    var kindRaw: String
    var date: Date
    /// False when only a calendar day is known (time is set to noon).
    var hasPreciseTime: Bool
    var merchant: String
    var note: String
    /// Excluded entries are shown but never count toward budgets or totals.
    var isExcluded: Bool
    /// Set when the user picks a category themselves.
    var userCategorized: Bool
    var currencyCode: String
    var createdAt: Date

    var category: BudgetCategory?
    var account: Account?

    init(amount: Decimal, kind: EntryKind, date: Date = .now, merchant: String, note: String = "", currencyCode: String, hasPreciseTime: Bool = true) {
        self.id = UUID()
        self.amount = amount
        self.kindRaw = kind.rawValue
        self.date = date
        self.hasPreciseTime = hasPreciseTime
        self.merchant = merchant
        self.note = note
        self.isExcluded = false
        self.userCategorized = false
        self.currencyCode = currencyCode
        self.createdAt = .now
    }

    var kind: EntryKind {
        get { EntryKind(rawValue: kindRaw) ?? .expense }
        set { kindRaw = newValue.rawValue }
    }

    var countsTowardBudget: Bool { kind == .expense && !isExcluded }
}

@Model
final class Bill {
    @Attribute(.unique) var id: UUID
    var name: String
    var amount: Decimal
    var nextDueDate: Date
    var frequencyRaw: String
    var isSubscription: Bool
    var isAutoPay: Bool
    /// Days before the due date to send a reminder; -1 turns reminders off.
    var remindDaysBefore: Int
    var note: String
    var createdAt: Date

    var category: BudgetCategory?
    /// With autopay on, the account Pebble takes the money from on each due date.
    var payFrom: Account?

    init(name: String, amount: Decimal, nextDueDate: Date, frequency: BillFrequency, isSubscription: Bool = false, isAutoPay: Bool = false, remindDaysBefore: Int = 2, note: String = "") {
        self.id = UUID()
        self.name = name
        self.amount = amount
        self.nextDueDate = nextDueDate
        self.frequencyRaw = frequency.rawValue
        self.isSubscription = isSubscription
        self.isAutoPay = isAutoPay
        self.remindDaysBefore = remindDaysBefore
        self.note = note
        self.createdAt = .now
    }

    var frequency: BillFrequency {
        get { BillFrequency(rawValue: frequencyRaw) ?? .monthly }
        set { frequencyRaw = newValue.rawValue }
    }

    var monthlyCost: Decimal { BillSchedule.monthlyCost(amount: amount, frequency: frequency) }
}

@Model
final class SavingsGoal {
    @Attribute(.unique) var id: UUID
    var name: String
    var symbol: String
    var colorHex: String
    var target: Decimal
    var targetDate: Date?
    /// No longer used (goals can't be archived). Kept so existing data still opens.
    var isArchived: Bool
    var createdAt: Date
    /// The step-by-step savings plan made for this goal, if any (JSON of StoredSavingsPlan).
    var planData: Data?

    @Relationship(deleteRule: .cascade, inverse: \GoalContribution.goal)
    var contributions: [GoalContribution] = []

    init(name: String, symbol: String, colorHex: String, target: Decimal, targetDate: Date? = nil) {
        self.id = UUID()
        self.name = name
        self.symbol = symbol
        self.colorHex = colorHex
        self.target = target
        self.targetDate = targetDate
        self.isArchived = false
        self.createdAt = .now
    }

    var saved: Decimal { contributions.reduce(Decimal.zero) { $0 + $1.amount } }

    var plan: StoredSavingsPlan? {
        get { planData.flatMap { try? JSONDecoder().decode(StoredSavingsPlan.self, from: $0) } }
        set { planData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
    var progress: Double { GoalMath.progress(saved: saved, target: target) }
    var isComplete: Bool { saved >= target }
}

@Model
final class GoalContribution {
    @Attribute(.unique) var id: UUID
    /// Positive for deposits, negative for withdrawals.
    var amount: Decimal
    var date: Date
    var note: String
    var goal: SavingsGoal?

    init(amount: Decimal, date: Date = .now, note: String = "") {
        self.id = UUID()
        self.amount = amount
        self.date = date
        self.note = note
    }
}
