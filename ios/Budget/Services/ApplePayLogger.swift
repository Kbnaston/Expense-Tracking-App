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
        /// Auto-add is a Pebble Plus feature and Plus isn't active.
        case needsPlus

        var isAdded: Bool { if case .added = self { true } else { false } }
        /// Worth a notification: the user paid but Pebble didn't add it, and wouldn't otherwise know.
        var needsTelling: Bool {
            switch self {
            case .added, .duplicate: false
            case .skipped, .paused, .needsPlus: true
            }
        }
    }

    enum LogError: Error, CustomLocalizedStringResourceConvertible {
        case unreadableAmount(String)

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .unreadableAmount(let text): "Pebble couldn't read the amount \"\(text)\"."
            }
        }
    }

    /// A plain-English line for the setup screen (and the notification when nothing was added).
    static func message(for outcome: Outcome, settings: AppSettings) -> String {
        switch outcome {
        case .added(let entry):
            let amount = settings.hideAmounts ? "A purchase" : entry.amount.currency(entry.currencyCode)
            return "\(amount) at \(entry.merchant) was added."
        case .duplicate: return "Skipped: it matched a purchase added a moment before, so it wasn't added twice."
        case .skipped(let card): return "Not added: \(card) is turned off under Your cards."
        case .paused: return "Not added: Auto-add purchases is turned off in Pebble."
        case .needsPlus: return "Not added: Auto-add Apple Pay is part of Pebble Plus. Open Pebble to unlock it."
        }
    }

    static func record(amount amountText: String, merchant rawMerchant: String?, card: String?,
                       context: ModelContext, settings: AppSettings, now: Date = .now) throws -> Outcome {
        guard let amount = AutoLog.parseAmount(amountText), amount < 100_000_000 else {
            throw LogError.unreadableAmount(String(amountText.prefix(40)))
        }
        guard settings.plusActive else { return .needsPlus }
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

    /// Returns no dialog on purpose: Shortcuts would show it as a second pop-up next to
    /// Pebble's own notification. Pebble's notification is the single confirmation.
    /// Every run is remembered for the setup screen, and anything not added says why in a
    /// notification, so a purchase is never dropped without the user knowing.
    @MainActor
    func perform() async throws -> some IntentResult {
        let context = Persistence.container.mainContext
        let settings = AppSettings.shared
        let outcome: ApplePayLogger.Outcome
        do {
            outcome = try ApplePayLogger.record(amount: amount, merchant: merchant, card: card, context: context, settings: settings)
        } catch {
            let reason = "Pebble couldn't read the payment amount from Wallet. Delete the Pebble: Apple Pay shortcut and add it again from Pebble › Auto-add Apple Pay."
            settings.applePayLastRun = ApplePayRun(date: .now, added: false, message: reason)
            NotificationManager.shared.notifyApplePayNotAdded(reason: reason)
            throw error
        }
        if case .added(let entry) = outcome {
            BudgetAlertEngine.evaluate(context: context, newEntries: [entry], settings: settings)
            NotificationManager.shared.notifyApplePay(entry: entry)
        }
        let message = ApplePayLogger.message(for: outcome, settings: settings)
        settings.applePayLastRun = ApplePayRun(date: .now, added: outcome.isAdded, message: message)
        if outcome.needsTelling { NotificationManager.shared.notifyApplePayNotAdded(reason: message) }
        return .result()
    }
}
