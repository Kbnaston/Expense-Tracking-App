import Foundation
import SwiftUI
import Observation

/// User preferences, persisted in UserDefaults. Nothing sensitive is stored here.
@Observable
@MainActor
final class AppSettings {
    static let shared = AppSettings()

    private enum Key {
        static let onboarded = "settings.onboarded"
        static let legalVersion = "settings.acceptedLegalVersion"
        static let appLock = "settings.appLock"
        static let lockGrace = "settings.lockGraceSeconds"
        static let privacyShield = "settings.privacyShield"
        static let hideAmounts = "settings.hideAmounts"
        static let budgetAlerts = "settings.budgetAlerts"
        static let warningThreshold = "settings.warningThreshold"
        static let rapidAlerts = "settings.rapidPurchaseAlerts"
        static let billReminders = "settings.billReminders"
        static let deductionAlerts = "settings.deductionAlerts"
        static let currency = "settings.currency"
        static let appearance = "settings.appearance"
        static let mainAccount = "settings.mainAccount"
        static let hiddenTips = "settings.hiddenTips"
        static let homePlanGoal = "settings.homePlanGoal"
        static let accentTheme = "settings.accentTheme"
        static let walletCards = "settings.walletCards"
        static let applePayEnabled = "settings.applePayEnabled"
        static let applePayLastRun = "settings.applePayLastRun"
        static let monthlyIncome = "settings.monthlyIncome"
        static let userName = "settings.userName"
        static let plusActive = "settings.plusActive"
        static let plusTestUnlocked = "settings.plusTestUnlocked"
        static let plusOfferPending = "settings.plusOfferPending"
    }

    private let defaults: UserDefaults

    var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: Key.onboarded) } }
    var acceptedLegalVersion: String { didSet { defaults.set(acceptedLegalVersion, forKey: Key.legalVersion) } }
    var appLockEnabled: Bool { didSet { defaults.set(appLockEnabled, forKey: Key.appLock) } }
    /// Seconds the app may be in the background before it locks again.
    var lockGracePeriod: Int { didSet { defaults.set(lockGracePeriod, forKey: Key.lockGrace) } }
    /// Blur the app in the app switcher.
    var privacyShieldEnabled: Bool { didSet { defaults.set(privacyShieldEnabled, forKey: Key.privacyShield) } }
    /// Show •••• instead of amounts (and keep amounts out of notifications).
    var hideAmounts: Bool { didSet { defaults.set(hideAmounts, forKey: Key.hideAmounts) } }
    var budgetAlertsEnabled: Bool { didSet { defaults.set(budgetAlertsEnabled, forKey: Key.budgetAlerts) } }
    var budgetWarningThreshold: Double { didSet { defaults.set(budgetWarningThreshold, forKey: Key.warningThreshold) } }
    var rapidPurchaseAlertsEnabled: Bool { didSet { defaults.set(rapidPurchaseAlertsEnabled, forKey: Key.rapidAlerts) } }
    var billRemindersEnabled: Bool { didSet { defaults.set(billRemindersEnabled, forKey: Key.billReminders) } }
    /// Tell the user whenever Pebble takes money out of an account by itself (autopay bills, Apple Pay).
    var deductionAlertsEnabled: Bool { didSet { defaults.set(deductionAlertsEnabled, forKey: Key.deductionAlerts) } }
    var currencyCode: String { didSet { defaults.set(currencyCode, forKey: Key.currency) } }
    var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }
    /// The app's accent colour, chosen in Settings.
    var accentTheme: AccentTheme { didSet { defaults.set(accentTheme.rawValue, forKey: Key.accentTheme) } }
    /// The account Quick Add uses by default and Home shows first after the total.
    var mainAccountID: UUID? { didSet { defaults.set(mainAccountID?.uuidString, forKey: Key.mainAccount) } }
    /// Tips and detected subscriptions the user said aren't relevant.
    var hiddenTips: Set<String> { didSet { defaults.set(Array(hiddenTips), forKey: Key.hiddenTips) } }
    /// The savings goal shown as a plan card on Home, if the user wants one.
    var homePlanGoalID: UUID? { didSet { defaults.set(homePlanGoalID?.uuidString, forKey: Key.homePlanGoal) } }
    /// Master switch for Apple Pay auto-add. Off makes Pebble ignore the shortcut.
    var applePayEnabled: Bool { didSet { defaults.set(applePayEnabled, forKey: Key.applePayEnabled) } }
    /// Apple Pay cards Pebble has seen, with whether to record them and which account they belong to.
    var walletCards: [WalletCard] { didSet { defaults.set(try? JSONEncoder().encode(walletCards), forKey: Key.walletCards) } }
    /// What happened the last time the Apple Pay shortcut reached Pebble, shown in the setup screen.
    var applePayLastRun: ApplePayRun? { didSet { defaults.set(try? JSONEncoder().encode(applePayLastRun), forKey: Key.applePayLastRun) } }
    /// What the user asked to be called, from the setup questions. Empty if they skipped it.
    var userName: String { didSet { defaults.set(userName, forKey: Key.userName) } }
    /// Whether Pebble Plus is unlocked. A cache of the App Store entitlement, refreshed by
    /// `PlusStore` on launch, so the Apple Pay shortcut can check it without waiting.
    var plusActive: Bool { didSet { defaults.set(plusActive, forKey: Key.plusActive) } }
    /// Debug builds only: a pretend purchase, for testing before the products exist on the App Store.
    var plusTestUnlocked: Bool { didSet { defaults.set(plusTestUnlocked, forKey: Key.plusTestUnlocked) } }
    /// Show the Pebble Plus offer once, right after the setup questions.
    var plusOfferPending: Bool { didSet { defaults.set(plusOfferPending, forKey: Key.plusOfferPending) } }
    /// Take-home pay per month, as the user last entered it (e.g. in the savings coach).
    var monthlyIncome: Decimal? {
        didSet { defaults.set(monthlyIncome.map { "\($0)" }, forKey: Key.monthlyIncome) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasCompletedOnboarding = defaults.bool(forKey: Key.onboarded)
        acceptedLegalVersion = defaults.string(forKey: Key.legalVersion) ?? ""
        appLockEnabled = defaults.bool(forKey: Key.appLock)
        lockGracePeriod = defaults.object(forKey: Key.lockGrace) as? Int ?? 0
        privacyShieldEnabled = defaults.object(forKey: Key.privacyShield) as? Bool ?? true
        hideAmounts = defaults.bool(forKey: Key.hideAmounts)
        budgetAlertsEnabled = defaults.object(forKey: Key.budgetAlerts) as? Bool ?? true
        budgetWarningThreshold = defaults.object(forKey: Key.warningThreshold) as? Double ?? 0.8
        rapidPurchaseAlertsEnabled = defaults.object(forKey: Key.rapidAlerts) as? Bool ?? true
        billRemindersEnabled = defaults.object(forKey: Key.billReminders) as? Bool ?? true
        deductionAlertsEnabled = defaults.object(forKey: Key.deductionAlerts) as? Bool ?? true
        currencyCode = defaults.string(forKey: Key.currency) ?? Locale.current.currency?.identifier ?? "USD"
        appearance = Appearance(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .system
        accentTheme = AccentTheme(rawValue: defaults.string(forKey: Key.accentTheme) ?? "") ?? .pebble
        mainAccountID = defaults.string(forKey: Key.mainAccount).flatMap(UUID.init(uuidString:))
        hiddenTips = Set(defaults.stringArray(forKey: Key.hiddenTips) ?? [])
        homePlanGoalID = defaults.string(forKey: Key.homePlanGoal).flatMap(UUID.init(uuidString:))
        applePayEnabled = defaults.object(forKey: Key.applePayEnabled) as? Bool ?? true
        walletCards = defaults.data(forKey: Key.walletCards).flatMap { try? JSONDecoder().decode([WalletCard].self, from: $0) } ?? []
        applePayLastRun = defaults.data(forKey: Key.applePayLastRun).flatMap { try? JSONDecoder().decode(ApplePayRun.self, from: $0) }
        monthlyIncome = defaults.string(forKey: Key.monthlyIncome).flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        userName = defaults.string(forKey: Key.userName) ?? ""
        plusActive = defaults.bool(forKey: Key.plusActive)
        plusTestUnlocked = defaults.bool(forKey: Key.plusTestUnlocked)
        plusOfferPending = defaults.bool(forKey: Key.plusOfferPending)
    }

    /// Forgets month-based tips hidden in earlier months, so the list doesn't grow forever.
    /// Hidden subscriptions and detected charges stay hidden.
    func pruneHiddenTips(now: Date = .now) {
        let month = Insights.monthKey(for: now)
        let monthly = ["income-", "over-", "slow-", "trim-"]
        let kept = hiddenTips.filter { key in !monthly.contains(where: key.hasPrefix) || key.hasSuffix(month) }
        if kept != hiddenTips { hiddenTips = kept }
    }

    var needsOnboarding: Bool {
        !hasCompletedOnboarding || acceptedLegalVersion != LegalDocument.currentVersion
    }

    func format(_ amount: Decimal) -> String {
        hideAmounts ? "••••" : amount.currency(currencyCode)
    }

    func compact(_ amount: Decimal) -> String {
        hideAmounts ? "••••" : amount.compactCurrency(currencyCode)
    }
}

/// The result of the last Apple Pay payment the shortcut sent to Pebble.
struct ApplePayRun: Codable, Equatable {
    var date: Date
    var added: Bool
    var message: String
}

/// A Wallet card Pebble has received an Apple Pay payment from.
struct WalletCard: Codable, Equatable, Identifiable {
    /// The card's name in simplified form, used to recognise it next time.
    var key: String
    /// The card's name as Wallet gives it, e.g. "DBS Altitude Visa".
    var name: String
    /// Off means Pebble ignores this card's payments.
    var isTracked = true
    /// The account its payments go to. Nil picks the best match.
    var accountID: UUID?
    var lastUsed: Date

    var id: String { key }
}

/// Light, dark, or follow the iPhone's setting.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
