import Foundation
import Observation
import SwiftData

struct LinkedItem: Decodable, Identifiable, Equatable {
    let itemId: String
    let institutionName: String?
    let status: String
    let needsSync: Bool
    let linkedAt: String
    var id: String { itemId }
    var needsReconnect: Bool { status == "login_required" || status == "revoked" }
}

struct RemoteAccount: Decodable {
    let id: String
    let itemId: String
    let institutionName: String?
    let name: String
    let officialName: String?
    let mask: String?
    let type: String
    let subtype: String?
    let currentBalance: Double?
    let availableBalance: Double?
    let creditLimit: Double?
    let currency: String
}

struct RemoteTransaction: Decodable {
    let id: String
    let accountId: String
    /// Plaid convention: positive = money out, negative = money in.
    let amount: Double
    let currency: String
    let date: String
    let authorizedDate: String?
    let datetime: String?
    let name: String
    let merchantName: String?
    let pending: Bool
    let category: String?
    let categoryDetailed: String?
}

/// Read-only bank sync through the Budget backend and Plaid.
@Observable
@MainActor
final class BankSyncService {
    static let shared = BankSyncService()

    private(set) var isSyncing = false
    private(set) var isLinking = false
    private(set) var items: [LinkedItem] = []
    private(set) var lastSyncedAt: Date?
    var lastError: String?

    private let api = APIClient.shared
    private let defaults = UserDefaults.standard
    private let cursorsKey = "plaid.cursors"
    private let lastSyncKey = "plaid.lastSync"

    private struct ItemsResponse: Decodable { let items: [LinkedItem] }
    private struct AccountsResponse: Decodable { let accounts: [RemoteAccount] }
    private struct SyncItem: Decodable {
        let itemId: String
        let status: String
        let nextCursor: String?
        let added: [RemoteTransaction]
        let modified: [RemoteTransaction]
        let removed: [String]
    }
    private struct SyncResponse: Decodable { let items: [SyncItem] }
    private struct LinkTokenRequest: Encodable { let itemId: String? }
    private struct LinkTokenResponse: Decodable { let linkToken: String }
    private struct ExchangeRequest: Encodable { let publicToken: String; let institutionId: String?; let institutionName: String? }
    private struct SyncRequest: Encodable { let cursors: [String: String] }

    init() {
        lastSyncedAt = defaults.object(forKey: lastSyncKey) as? Date
    }

    var itemsNeedingAttention: [LinkedItem] { items.filter(\.needsReconnect) }

    func refreshItems() async {
        guard AuthService.shared.isSignedIn else { items = []; return }
        if let response: ItemsResponse = try? await api.request("GET", "plaid/items") {
            items = response.items
        }
    }

    /// Opens Plaid Link to connect a new bank, or to re-authenticate one (`reconnecting`).
    func linkBank(context: ModelContext, reconnecting itemId: String? = nil) async throws {
        isLinking = true
        defer { isLinking = false }
        let token: LinkTokenResponse = try await api.request("POST", "plaid/link-token", body: LinkTokenRequest(itemId: itemId))
        let result = try await PlaidLinkFlow.open(linkToken: token.linkToken)
        if itemId == nil {
            try await api.send("POST", "plaid/exchange", body: ExchangeRequest(
                publicToken: result.publicToken, institutionId: result.institutionId, institutionName: result.institutionName))
        }
        await refreshItems()
        await sync(context: context)
    }

    func unlink(itemId: String, context: ModelContext) async throws {
        try await api.send("DELETE", "plaid/items/\(itemId)")
        let target: String? = itemId
        let linked = try context.fetch(FetchDescriptor<Account>(predicate: #Predicate { $0.plaidItemId == target }))
        for account in linked { context.delete(account) } // cascades to its synced transactions
        try context.save()
        var cursors = storedCursors
        cursors.removeValue(forKey: itemId)
        defaults.set(cursors, forKey: cursorsKey)
        await refreshItems()
    }

    func syncIfStale(context: ModelContext, maxAge: TimeInterval = 15 * 60) async {
        guard AuthService.shared.isSignedIn else { return }
        await refreshItems()
        let stale = lastSyncedAt.map { Date.now.timeIntervalSince($0) > maxAge } ?? true
        if stale || items.contains(where: \.needsSync) { await sync(context: context) }
    }

    func sync(context: ModelContext) async {
        guard !isSyncing, AuthService.shared.isSignedIn else { return }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }
        do {
            try await syncAccounts(context)
            let cursors = storedCursors
            let response: SyncResponse = try await api.request(
                "POST", "plaid/transactions/sync", body: SyncRequest(cursors: cursors))

            let categories = DefaultData.categoriesByKey(context)
            let accounts = try accountsByPlaidId(context)
            var existing = try syncedEntriesById(context)
            var newCursors = cursors
            var newExpenses: [LedgerEntry] = []
            for item in response.items {
                newExpenses += apply(item, context: context, categories: categories, accounts: accounts, existing: &existing)
                if let cursor = item.nextCursor { newCursors[item.itemId] = cursor }
            }
            try context.save()
            // Commit cursors only after the data is safely saved.
            defaults.set(newCursors, forKey: cursorsKey)
            lastSyncedAt = .now
            defaults.set(lastSyncedAt, forKey: lastSyncKey)
            await refreshItems()
            BudgetAlertEngine.evaluate(context: context, newEntries: newExpenses)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Called on sign-out: forget server-side state, keep the user's local data.
    func resetLocalState() {
        defaults.removeObject(forKey: cursorsKey)
        defaults.removeObject(forKey: lastSyncKey)
        items = []
        lastSyncedAt = nil
        lastError = nil
    }

    // MARK: - Private

    private var storedCursors: [String: String] {
        defaults.dictionary(forKey: cursorsKey) as? [String: String] ?? [:]
    }

    private func syncAccounts(_ context: ModelContext) async throws {
        let response: AccountsResponse = try await api.request("GET", "plaid/accounts")
        let existing = try accountsByPlaidId(context)
        for remote in response.accounts {
            let account: Account
            if let found = existing[remote.id] {
                account = found
            } else {
                account = Account(name: remote.name, kind: Self.kind(for: remote), currencyCode: remote.currency)
                context.insert(account)
                account.plaidAccountId = remote.id
            }
            account.name = remote.name
            account.institution = remote.institutionName
            account.mask = remote.mask
            account.plaidItemId = remote.itemId
            account.currencyCode = remote.currency
            account.balance = Decimal.money(remote.currentBalance ?? 0)
            account.availableBalance = remote.availableBalance.map(Decimal.money)
            account.lastSynced = .now
        }
    }

    private func apply(_ item: SyncItem, context: ModelContext, categories: [String: BudgetCategory],
                       accounts: [String: Account], existing: inout [String: LedgerEntry]) -> [LedgerEntry] {
        var newExpenses: [LedgerEntry] = []
        for remote in item.added + item.modified {
            let mapped = CategoryMapper.map(primary: remote.category, detailed: remote.categoryDetailed, plaidAmount: remote.amount)
            let entry: LedgerEntry
            if let found = existing[remote.id] {
                entry = found
            } else {
                entry = LedgerEntry(amount: 0, kind: mapped.kind, merchant: "", currencyCode: remote.currency)
                context.insert(entry)
                entry.externalId = remote.id
                existing[remote.id] = entry
                if mapped.kind == .expense { newExpenses.append(entry) }
            }
            let (date, precise) = Self.parseDate(remote)
            entry.amount = Decimal.money(abs(remote.amount))
            entry.kind = mapped.kind
            entry.date = date
            entry.hasPreciseTime = precise
            entry.merchant = remote.merchantName ?? remote.name
            entry.isPending = remote.pending
            entry.bankCategory = remote.categoryDetailed ?? remote.category
            entry.currencyCode = remote.currency
            if !entry.userCategorized { entry.category = categories[mapped.key] }
            entry.account = accounts[remote.accountId]
        }
        for id in item.removed {
            if let entry = existing.removeValue(forKey: id) { context.delete(entry) }
        }
        return newExpenses
    }

    private func accountsByPlaidId(_ context: ModelContext) throws -> [String: Account] {
        let linked = try context.fetch(FetchDescriptor<Account>(predicate: #Predicate { $0.plaidAccountId != nil }))
        return Dictionary(linked.compactMap { a in a.plaidAccountId.map { ($0, a) } }, uniquingKeysWith: { a, _ in a })
    }

    private func syncedEntriesById(_ context: ModelContext) throws -> [String: LedgerEntry] {
        let synced = try context.fetch(FetchDescriptor<LedgerEntry>(predicate: #Predicate { $0.externalId != nil }))
        return Dictionary(synced.compactMap { e in e.externalId.map { ($0, e) } }, uniquingKeysWith: { a, _ in a })
    }

    nonisolated static func kind(for remote: RemoteAccount) -> AccountKind {
        let subtype = remote.subtype ?? ""
        switch remote.type {
        case "depository":
            if ["savings", "money market", "cd", "hsa"].contains(subtype) { return .savings }
            if ["paypal", "prepaid", "cash management"].contains(subtype) { return .wallet }
            return .checking
        case "credit": return .credit
        case "loan": return .loan
        case "investment", "brokerage": return .investment
        default: return .other
        }
    }

    /// Prefers the exact authorisation time; otherwise uses noon on the bank's date.
    nonisolated static func parseDate(_ remote: RemoteTransaction, calendar: Calendar = .current) -> (Date, Bool) {
        if let raw = remote.datetime, let date = try? Date(raw, strategy: .iso8601) { return (date, true) }
        let parts = (remote.authorizedDate ?? remote.date).split(separator: "-").compactMap { Int($0) }
        if parts.count == 3,
           let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) {
            return (date, false)
        }
        return (.now, false)
    }
}
