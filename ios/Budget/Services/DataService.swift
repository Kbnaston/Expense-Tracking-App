import Foundation
import SwiftData

@MainActor
enum DataService {
    // MARK: Export

    static func exportRows(_ context: ModelContext) throws -> [ExportRow] {
        let entries = try context.fetch(FetchDescriptor<LedgerEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)]))
        return entries.map { e in
            ExportRow(date: e.date, merchant: e.merchant, category: e.category?.name ?? "Uncategorized",
                      account: e.account?.displayName ?? "", kind: e.kindRaw, amount: e.amount,
                      currency: e.currencyCode, pending: e.isPending, excluded: e.isExcluded, note: e.note)
        }
    }

    /// Writes a CSV of all transactions to a protected temporary file for the share sheet.
    static func exportCSV(_ context: ModelContext) throws -> URL {
        try write(Data(CSVExporter.csv(exportRows(context)).utf8), name: "Transactions", ext: "csv")
    }

    /// Writes a complete JSON backup of everything stored on this iPhone.
    static func exportBackup(_ context: ModelContext) throws -> URL {
        let accounts = try context.fetch(FetchDescriptor<Account>())
        let categories = try context.fetch(FetchDescriptor<BudgetCategory>(sortBy: [SortDescriptor(\.sortOrder)]))
        let bills = try context.fetch(FetchDescriptor<Bill>())
        let goals = try context.fetch(FetchDescriptor<SavingsGoal>())
        let accountDTOs: [BackupDocument.AccountDTO] = accounts.map {
            BackupDocument.AccountDTO(name: $0.name, kind: $0.kindRaw, institution: $0.institution,
                                      balance: $0.balance, currency: $0.currencyCode, linked: $0.isLinked)
        }
        let categoryDTOs: [BackupDocument.CategoryDTO] = categories.map {
            BackupDocument.CategoryDTO(name: $0.name, monthlyLimit: $0.monthlyLimit, isIncome: $0.isIncome)
        }
        let billDTOs: [BackupDocument.BillDTO] = bills.map {
            BackupDocument.BillDTO(name: $0.name, amount: $0.amount, nextDueDate: $0.nextDueDate, frequency: $0.frequencyRaw,
                                   isSubscription: $0.isSubscription, isAutoPay: $0.isAutoPay, category: $0.category?.name)
        }
        var goalDTOs: [BackupDocument.GoalDTO] = []
        for goal in goals {
            let contributions: [BackupDocument.ContributionDTO] = goal.contributions.map {
                BackupDocument.ContributionDTO(amount: $0.amount, date: $0.date, note: $0.note)
            }
            goalDTOs.append(BackupDocument.GoalDTO(name: goal.name, target: goal.target, saved: goal.saved,
                                                   targetDate: goal.targetDate, contributions: contributions))
        }
        let document = BackupDocument(exportedAt: .now, appVersion: AppInfo.version, accounts: accountDTOs,
                                      categories: categoryDTOs, transactions: try exportRows(context),
                                      bills: billDTOs, goals: goalDTOs)
        return try write(document.jsonData(), name: "Backup", ext: "json")
    }

    nonisolated static func write(_ data: Data, name: String, ext: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Exports", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder) // never leave old exports lying around
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Date.now.formatted(.iso8601.year().month().day())
        let url = folder.appending(path: "Budget-\(name)-\(stamp).\(ext)")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    nonisolated static func clearExports() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appending(path: "Exports"))
    }

    // MARK: Erase

    /// Deletes every record on this device and re-creates the default categories.
    static func eraseAll(_ context: ModelContext) throws {
        // Delete record by record: SwiftData's batch delete fails on required
        // relationships (e.g. a goal's contributions).
        try deleteAll(GoalContribution.self, in: context)
        try deleteAll(SavingsGoal.self, in: context)
        try deleteAll(LedgerEntry.self, in: context)
        try deleteAll(Bill.self, in: context)
        try deleteAll(Account.self, in: context)
        try deleteAll(BudgetCategory.self, in: context)
        try context.save()
        NotificationManager.shared.cancelAll()
        BankSyncService.shared.resetLocalState()
        clearExports()
        DefaultData.seedIfNeeded(context)
    }

    private static func deleteAll<T: PersistentModel>(_ type: T.Type, in context: ModelContext) throws {
        for item in try context.fetch(FetchDescriptor<T>()) { context.delete(item) }
    }
}

enum AppInfo {
    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(v) (\(b))"
    }

    /// Replace with your real support address before release.
    static let supportEmail = "support@example.com"
}
