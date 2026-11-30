import Foundation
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
        static let currency = "settings.currency"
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
    var currencyCode: String { didSet { defaults.set(currencyCode, forKey: Key.currency) } }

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
        currencyCode = defaults.string(forKey: Key.currency) ?? Locale.current.currency?.identifier ?? "USD"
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
