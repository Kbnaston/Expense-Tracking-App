import CryptoKit
import Foundation
import SwiftData

/// Everything a user has in Pebble, as plain values: accounts, categories, transactions,
/// bills, goals and the settings that shape their budget. Saved to their account so it
/// can be restored on another device. IDs are kept so links (a bill's account, a
/// transaction's category) survive the round trip.
struct AppSnapshot: Codable, Equatable {
    static let currentSchema = 1

    var schema = currentSchema
    var accounts: [AccountDTO] = []
    var categories: [CategoryDTO] = []
    var transactions: [EntryDTO] = []
    var bills: [BillDTO] = []
    var goals: [GoalDTO] = []
    var contributions: [ContributionDTO] = []
    var settings = SettingsDTO()

    // Amounts are strings so no precision is lost; dates are seconds since 1970.
    struct AccountDTO: Codable, Equatable {
        var id: UUID, name: String, institution: String?, kind: String, balance: String, currency: String
        var mask: String?, createdAt: Double, colorHex: String?
    }

    struct CategoryDTO: Codable, Equatable {
        var id: UUID, key: String?, name: String, symbol: String, colorHex: String
        var monthlyLimit: String?, isIncome: Bool, sortOrder: Int
    }

    struct EntryDTO: Codable, Equatable {
        var id: UUID, amount: String, kind: String, date: Double, hasPreciseTime: Bool, merchant: String, note: String
        var isExcluded: Bool, userCategorized: Bool, currency: String, createdAt: Double
        var categoryID: UUID?, accountID: UUID?
    }

    struct BillDTO: Codable, Equatable {
        var id: UUID, name: String, amount: String, nextDueDate: Double, frequency: String
        var isSubscription: Bool, isAutoPay: Bool, remindDaysBefore: Int, note: String, createdAt: Double
        var categoryID: UUID?, payFromID: UUID?
    }

    struct GoalDTO: Codable, Equatable {
        var id: UUID, name: String, symbol: String, colorHex: String, target: String, targetDate: Double?
        var isArchived: Bool, createdAt: Double, plan: Data?
    }

    struct ContributionDTO: Codable, Equatable {
        var id: UUID, goalID: UUID, amount: String, date: Double, note: String
    }

    struct SettingsDTO: Codable, Equatable {
        var currencyCode: String?
        var monthlyIncome: String?
        var mainAccountID: UUID?
        var homePlanGoalID: UUID?
    }

    /// Whether there's anything the user made, beyond the built-in categories.
    var hasUserData: Bool {
        !accounts.isEmpty || !transactions.isEmpty || !bills.isEmpty || !goals.isEmpty
            || settings.monthlyIncome != nil || categories.contains { $0.monthlyLimit != nil }
    }

    // MARK: Encoding

    /// Stable JSON: keys sorted and lists ordered by ID, so the same data always gives the same bytes.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// A short fingerprint used to tell whether anything changed since the last save.
    func fingerprint() throws -> String {
        SHA256.hash(data: try encoded()).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Capture

    @MainActor
    static func capture(_ context: ModelContext, settings: AppSettings) throws -> AppSnapshot {
        func text(_ value: Decimal) -> String { "\(value)" }
        func time(_ date: Date) -> Double { date.timeIntervalSince1970 }

        var snapshot = AppSnapshot()
        snapshot.accounts = try context.fetch(FetchDescriptor<Account>()).map {
            AccountDTO(id: $0.id, name: $0.name, institution: $0.institution, kind: $0.kindRaw, balance: text($0.balance),
                       currency: $0.currencyCode, mask: $0.mask, createdAt: time($0.createdAt), colorHex: $0.colorHex)
        }
        snapshot.categories = try context.fetch(FetchDescriptor<BudgetCategory>()).map {
            CategoryDTO(id: $0.id, key: $0.key, name: $0.name, symbol: $0.symbol, colorHex: $0.colorHex,
                        monthlyLimit: $0.monthlyLimit.map(text), isIncome: $0.isIncome, sortOrder: $0.sortOrder)
        }
        snapshot.transactions = try context.fetch(FetchDescriptor<LedgerEntry>()).map {
            EntryDTO(id: $0.id, amount: text($0.amount), kind: $0.kindRaw, date: time($0.date), hasPreciseTime: $0.hasPreciseTime,
                     merchant: $0.merchant, note: $0.note, isExcluded: $0.isExcluded, userCategorized: $0.userCategorized,
                     currency: $0.currencyCode, createdAt: time($0.createdAt), categoryID: $0.category?.id, accountID: $0.account?.id)
        }
        snapshot.bills = try context.fetch(FetchDescriptor<Bill>()).map {
            BillDTO(id: $0.id, name: $0.name, amount: text($0.amount), nextDueDate: time($0.nextDueDate), frequency: $0.frequencyRaw,
                    isSubscription: $0.isSubscription, isAutoPay: $0.isAutoPay, remindDaysBefore: $0.remindDaysBefore,
                    note: $0.note, createdAt: time($0.createdAt), categoryID: $0.category?.id, payFromID: $0.payFrom?.id)
        }
        let goals = try context.fetch(FetchDescriptor<SavingsGoal>())
        snapshot.goals = goals.map {
            GoalDTO(id: $0.id, name: $0.name, symbol: $0.symbol, colorHex: $0.colorHex, target: text($0.target),
                    targetDate: $0.targetDate.map(time), isArchived: $0.isArchived, createdAt: time($0.createdAt), plan: $0.planData)
        }
        snapshot.contributions = goals.flatMap { goal in
            goal.contributions.map {
                ContributionDTO(id: $0.id, goalID: goal.id, amount: text($0.amount), date: time($0.date), note: $0.note)
            }
        }
        snapshot.settings = SettingsDTO(currencyCode: settings.currencyCode, monthlyIncome: settings.monthlyIncome.map(text),
                                        mainAccountID: settings.mainAccountID, homePlanGoalID: settings.homePlanGoalID)
        snapshot.sortByID()
        return snapshot
    }

    private mutating func sortByID() {
        accounts.sort { $0.id.uuidString < $1.id.uuidString }
        categories.sort { $0.id.uuidString < $1.id.uuidString }
        transactions.sort { $0.id.uuidString < $1.id.uuidString }
        bills.sort { $0.id.uuidString < $1.id.uuidString }
        goals.sort { $0.id.uuidString < $1.id.uuidString }
        contributions.sort { $0.id.uuidString < $1.id.uuidString }
    }

    // MARK: Restore

    /// Replaces everything on this device with the snapshot.
    @MainActor
    func restore(into context: ModelContext, settings: AppSettings) throws {
        guard schema <= Self.currentSchema else { throw RestoreError.newerVersion }
        func number(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) ?? 0 }
        func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

        for item in try context.fetch(FetchDescriptor<GoalContribution>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<SavingsGoal>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<LedgerEntry>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<Bill>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<Account>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<BudgetCategory>()) { context.delete(item) }
        // Save the deletes first so the unique IDs are free to use again.
        try context.save()

        var accountsByID: [UUID: Account] = [:]
        for dto in accounts {
            let account = Account(name: dto.name, kind: AccountKind(rawValue: dto.kind) ?? .other, balance: number(dto.balance),
                                  currencyCode: dto.currency, institution: dto.institution)
            account.id = dto.id
            account.kindRaw = dto.kind
            account.mask = dto.mask
            account.createdAt = date(dto.createdAt)
            account.colorHex = dto.colorHex
            context.insert(account)
            accountsByID[dto.id] = account
        }

        var categoriesByID: [UUID: BudgetCategory] = [:]
        for dto in categories {
            let category = BudgetCategory(name: dto.name, symbol: dto.symbol, colorHex: dto.colorHex,
                                          monthlyLimit: dto.monthlyLimit.map(number), isIncome: dto.isIncome,
                                          sortOrder: dto.sortOrder, key: dto.key)
            category.id = dto.id
            context.insert(category)
            categoriesByID[dto.id] = category
        }

        for dto in transactions {
            let entry = LedgerEntry(amount: number(dto.amount), kind: EntryKind(rawValue: dto.kind) ?? .expense, date: date(dto.date),
                                    merchant: dto.merchant, note: dto.note, currencyCode: dto.currency, hasPreciseTime: dto.hasPreciseTime)
            entry.id = dto.id
            entry.kindRaw = dto.kind
            entry.isExcluded = dto.isExcluded
            entry.userCategorized = dto.userCategorized
            entry.createdAt = date(dto.createdAt)
            context.insert(entry)
            entry.category = dto.categoryID.flatMap { categoriesByID[$0] }
            entry.account = dto.accountID.flatMap { accountsByID[$0] }
        }

        for dto in bills {
            let bill = Bill(name: dto.name, amount: number(dto.amount), nextDueDate: date(dto.nextDueDate),
                            frequency: BillFrequency(rawValue: dto.frequency) ?? .monthly, isSubscription: dto.isSubscription,
                            isAutoPay: dto.isAutoPay, remindDaysBefore: dto.remindDaysBefore, note: dto.note)
            bill.id = dto.id
            bill.frequencyRaw = dto.frequency
            bill.createdAt = date(dto.createdAt)
            context.insert(bill)
            bill.category = dto.categoryID.flatMap { categoriesByID[$0] }
            bill.payFrom = dto.payFromID.flatMap { accountsByID[$0] }
        }

        var goalsByID: [UUID: SavingsGoal] = [:]
        for dto in goals {
            let goal = SavingsGoal(name: dto.name, symbol: dto.symbol, colorHex: dto.colorHex, target: number(dto.target),
                                   targetDate: dto.targetDate.map(date))
            goal.id = dto.id
            goal.isArchived = dto.isArchived
            goal.createdAt = date(dto.createdAt)
            goal.planData = dto.plan
            context.insert(goal)
            goalsByID[dto.id] = goal
        }

        for dto in contributions {
            guard let goal = goalsByID[dto.goalID] else { continue }
            let contribution = GoalContribution(amount: number(dto.amount), date: date(dto.date), note: dto.note)
            contribution.id = dto.id
            context.insert(contribution)
            contribution.goal = goal
        }

        try context.save()

        if let code = self.settings.currencyCode, !code.isEmpty { settings.currencyCode = code }
        settings.monthlyIncome = self.settings.monthlyIncome.map(number)
        settings.mainAccountID = self.settings.mainAccountID
        settings.homePlanGoalID = self.settings.homePlanGoalID
    }

    enum RestoreError: LocalizedError {
        case newerVersion
        var errorDescription: String? {
            "Your saved data was made with a newer version of Pebble. Update the app to use it on this device."
        }
    }
}
