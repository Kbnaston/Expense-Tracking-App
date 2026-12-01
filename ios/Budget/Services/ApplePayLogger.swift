import AppIntents
import Foundation
import SwiftData

/// Saves an Apple Pay payment as an expense. Used by the Shortcuts action below.
@MainActor
enum ApplePayLogger {
    static let note = "Added from Apple Pay"

    enum Outcome {
        case added(LedgerEntry)
        case duplicate
        /// The user turned this card off in Pebble.
        case skipped(card: String)
        /// Auto-add is switched off in Pebble.
        case paused
    }

    enum LogError: Error, CustomLocalizedStringResourceConvertible {
        case unreadableAmount(String)

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .unreadableAmount(let text): "Pebble couldn't read the amount \"\(text)\"."
            }
        }
    }

    static func record(amount amountText: String, merchant rawMerchant: String?, card: String?,
                       context: ModelContext, settings: AppSettings, now: Date = .now) throws -> Outcome {
        guard let amount = AutoLog.parseAmount(amountText), amount < 100_000_000 else {
            throw LogError.unreadableAmount(String(amountText.prefix(40)))
        }
        guard settings.applePayEnabled else { return .paused }
        let walletCard = remember(card: card, settings: settings, now: now)
        if let walletCard, !walletCard.isTracked { return .skipped(card: walletCard.name) }

        let cleaned = AutoLog.cleanMerchant(rawMerchant)
        let merchant = cleaned.isEmpty ? "Apple Pay" : cleaned

        let since = Calendar.current.date(byAdding: .day, value: -365, to: now) ?? .distantPast
        let expense = EntryKind.expense.rawValue
        let history = (try? context.fetch(FetchDescriptor<LedgerEntry>(
            predicate: #Predicate { $0.date >= since && $0.kindRaw == expense }))) ?? []

        let recent = history.filter { abs($0.date.timeIntervalSince(now)) < 300 }.map { ($0.amount, $0.merchant, $0.date) }
        if AutoLog.isDuplicate(amount: amount, merchant: merchant, at: now, recent: recent) { return .duplicate }

        DefaultData.seedIfNeeded(context)
        let categories = (try? context.fetch(FetchDescriptor<BudgetCategory>())) ?? []
        let past = history.map { AutoLog.Past(merchant: $0.merchant, categoryID: $0.category?.id,
                                              userCategorized: $0.userCategorized, date: $0.date) }
        let category: BudgetCategory? = {
            if let id = AutoLog.learnedCategory(for: merchant, history: past),
               let found = categories.first(where: { $0.id == id && !$0.isIncome }) { return found }
            guard let key = AutoLog.keywordCategoryKey(for: merchant) else { return nil }
            return categories.first { $0.key == key }
        }()

        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        let info = accounts.map { AutoLog.AccountInfo(id: $0.id, name: $0.name, institution: $0.institution, mask: $0.mask) }
        // The account chosen for this card, then a match by name or digits, then the main account,
        // then the only everyday account if there's just one.
        let chosen = walletCard?.accountID.flatMap { id in accounts.contains { $0.id == id } ? id : nil }
        let main = settings.mainAccountID.flatMap { id in accounts.contains { $0.id == id } ? id : nil }
        let spendable = accounts.filter { $0.kind.isSpendable || $0.kind == .credit }
        let onlyOne = spendable.count == 1 ? spendable.first?.id : nil
        let accountID = chosen ?? AutoLog.matchAccount(card: card, accounts: info) ?? main ?? onlyOne

        let entry = LedgerEntry(amount: amount, kind: .expense, date: now, merchant: merchant,
                                note: note, currencyCode: settings.currencyCode)
        entry.category = category
        entry.account = accounts.first { $0.id == accountID }
        context.insert(entry)
        AccountBalance.apply(entry)
        try context.save()
        return .added(entry)
    }

    /// Adds the card to the "Your cards" list the first time it's used, and updates when it was last used.
    private static func remember(card: String?, settings: AppSettings, now: Date) -> WalletCard? {
        let name = AutoLog.cleanMerchant(card)
        let key = AutoLog.matchKey(name)
        guard !key.isEmpty else { return nil }
        if let index = settings.walletCards.firstIndex(where: { $0.key == key }) {
            settings.walletCards[index].name = name
            settings.walletCards[index].lastUsed = now
            return settings.walletCards[index]
        }
        let new = WalletCard(key: key, name: name, lastUsed: now)
        settings.walletCards.append(new)
        return new
    }
}

/// The Shortcuts action. In a Wallet "Transaction" automation it adds every Apple Pay
/// payment to Pebble without opening the app. Nothing leaves the iPhone.
struct LogApplePayPurchaseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Apple Pay Purchase"
    static let description = IntentDescription(
        "Adds a purchase to Pebble. Use it in a Wallet automation so Apple Pay payments are added for you.",
        categoryName: "Transactions")
    static let openAppWhenRun = false

    @Parameter(title: "Amount", description: "Use the automation's Amount.")
    var amount: String

    @Parameter(title: "Merchant", description: "Use the automation's Merchant.")
    var merchant: String?

    @Parameter(title: "Card", description: "Use the automation's Card or Pass, so Pebble can pick the matching account.")
    var card: String?

    static var parameterSummary: some ParameterSummary {
        // All three on one line, so nothing is hidden behind "Show More" during setup.
        Summary("Log \(\.$amount) at \(\.$merchant) paid with \(\.$card)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = Persistence.container.mainContext
        let settings = AppSettings.shared
        switch try ApplePayLogger.record(amount: amount, merchant: merchant, card: card, context: context, settings: settings) {
        case .duplicate:
            return .result(dialog: "Already added.")
        case .paused:
            return .result(dialog: "Not added. Auto-add is turned off in Pebble.")
        case .skipped(let card):
            return .result(dialog: "Not added. \(card) is turned off in Pebble.")
        case .added(let entry):
            BudgetAlertEngine.evaluate(context: context, newEntries: [entry], settings: settings)
            NotificationManager.shared.notifyApplePay(entry: entry)
            let where_ = entry.category.map { " in \($0.name)" } ?? ""
            return .result(dialog: "Added \(settings.format(entry.amount)) at \(entry.merchant)\(where_).")
        }
    }
}
