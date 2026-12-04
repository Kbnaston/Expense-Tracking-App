import Foundation
import SwiftData
import UserNotifications

/// Local notifications for bill reminders, budget limits and unusual spending.
/// All alerts are computed on the device; nothing is sent to a push server.
@MainActor
final class NotificationManager {
    static let shared = NotificationManager()

    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard
    private var settings: AppSettings { AppSettings.shared }

    @discardableResult
    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    // MARK: Bills

    private static func billIdentifier(_ id: UUID) -> String { "bill.\(id.uuidString)" }

    func scheduleReminder(for bill: Bill) {
        cancelReminder(for: bill.id)
        guard settings.billRemindersEnabled,
              let fireDate = BillSchedule.reminderDate(due: bill.nextDueDate, daysBefore: bill.remindDaysBefore),
              fireDate > .now else { return }

        let days = bill.remindDaysBefore
        let when = days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days"
        let content = UNMutableNotificationContent()
        content.title = bill.isSubscription ? "\(bill.name) renews \(when)" : "\(bill.name) is due \(when)"
        if settings.hideAmounts {
            content.body = bill.isAutoPay ? "Set to pay automatically." : "Tap to review your upcoming bills."
        } else {
            let amount = bill.amount.currency(settings.currencyCode)
            content.body = bill.isAutoPay ? "\(amount) will be paid automatically." : "\(amount) — tap to review."
        }
        content.sound = .default
        content.threadIdentifier = "bills"
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.billIdentifier(bill.id), content: content, trigger: trigger))
    }

    func cancelReminder(for id: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [Self.billIdentifier(id)])
    }

    func rescheduleAll(_ bills: [Bill]) {
        for bill in bills { scheduleReminder(for: bill) }
    }

    func rescheduleAll(context: ModelContext) {
        rescheduleAll((try? context.fetch(FetchDescriptor<Bill>())) ?? [])
    }

    func cancelAll() {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    // MARK: Budget & spending alerts

    func notifyBudget(category: BudgetCategory, spent: Decimal, limit: Decimal, level: AlertRules.Level, month: Date) {
        let base = "alert.budget.\(category.id.uuidString).\(Self.monthKey(month))"
        let key = "\(base).\(level.rawValue)"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        if level == .exceeded { defaults.set(true, forKey: "\(base).\(AlertRules.Level.warning.rawValue)") }

        let percent = Int(((spent / limit).doubleValue * 100).rounded())
        let title = level == .exceeded ? (spent == limit ? "Budget hit: \(category.name)" : "Over budget: \(category.name)")
            : "\(category.name) is at \(percent)% of budget"
        let body: String
        if settings.hideAmounts {
            body = "You've used \(percent)% of this month's \(category.name) budget."
        } else {
            let code = settings.currencyCode
            body = level == .exceeded
                ? "You've spent \(spent.currency(code)) of your \(limit.currency(code)) limit this month."
                : "\((limit - spent).currency(code)) left for the rest of the month."
        }
        deliverNow(identifier: key, title: title, body: body, thread: "budgets")
    }

    func notifyRapidPurchases(on day: Date, message: String) {
        let key = "alert.rapid.\(Self.dayKey(day))"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        deliverNow(identifier: key, title: "Lots of purchases today", body: message, thread: "spending")
    }

    // MARK: Automatic deductions

    /// Tells the user Pebble has taken money out of an account by itself, and what the balance is now.
    /// `source` says why, e.g. "Rent was paid automatically" or "Apple Pay at Blue Door Café".
    func notifyDeduction(entry: LedgerEntry, source: String) {
        guard settings.deductionAlertsEnabled, let account = entry.account else { return }
        let title = source
        let body: String
        if settings.hideAmounts {
            body = "Taken from \(account.name). Open Pebble to see the details."
        } else {
            let code = account.currencyCode
            let balance = account.kind.isLiability
                ? "\(account.balance.currency(code)) now owed"
                : "balance now \(account.balance.currency(code))"
            body = "\(entry.amount.currency(code)) taken from \(account.name), \(balance)."
        }
        deliverNow(identifier: "deduction.\(entry.id.uuidString)", title: title, body: body, thread: "deductions")
    }

    /// Tells the user an Apple Pay purchase was recorded, which budget it went to, and how much
    /// was taken from which account (or that it still needs an account).
    /// Tells the user an Apple Pay payment reached Pebble but wasn't added, and why.
    func notifyApplePayNotAdded(reason: String) {
        deliverNow(identifier: "applepay.notadded.\(UUID().uuidString)", title: "Apple Pay purchase not added",
                   body: reason, thread: "deductions")
    }

    func notifyApplePay(entry: LedgerEntry) {
        guard settings.deductionAlertsEnabled else { return }
        let code = entry.account?.currencyCode ?? settings.currencyCode
        let title = settings.hideAmounts
            ? "Apple Pay at \(entry.merchant) recorded"
            : "Apple Pay: \(entry.amount.currency(code)) at \(entry.merchant)"
        var parts: [String] = []
        if let category = entry.category { parts.append("Added to \(category.name).") }
        if let account = entry.account {
            if settings.hideAmounts {
                parts.append("Taken from \(account.name).")
            } else {
                let balance = account.kind.isLiability
                    ? "\(account.balance.currency(code)) now owed"
                    : "balance now \(account.balance.currency(code))"
                parts.append("Taken from \(account.name), \(balance).")
            }
        } else {
            parts.append("No account was taken from. Choose this card's account in Pebble › Auto-add Apple Pay.")
        }
        deliverNow(identifier: "applepay.\(entry.id.uuidString)", title: title, body: parts.joined(separator: " "), thread: "deductions")
    }

    private func deliverNow(identifier: String, title: String, body: String, thread: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = thread
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    private static func monthKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)"
    }

    private static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}

@MainActor
enum BudgetAlertEngine {
    /// Checks budget limits and unusual spending after new transactions arrive.
    static func evaluate(context: ModelContext, newEntries: [LedgerEntry] = [], settings: AppSettings = .shared, now: Date = .now) {
        if settings.budgetAlertsEnabled {
            let month = MonthRange.interval(containing: now)
            let categories = (try? context.fetch(FetchDescriptor<BudgetCategory>())) ?? []
            for category in categories {
                guard !category.isIncome, !AlertRules.skipsBudgetAlerts(categoryKey: category.key),
                      let limit = category.monthlyLimit, limit > 0 else { continue }
                let spent = category.spent(in: month)
                if let level = AlertRules.level(spent: spent, limit: limit, warningThreshold: settings.budgetWarningThreshold) {
                    NotificationManager.shared.notifyBudget(category: category, spent: spent, limit: limit, level: level, month: now)
                }
            }
        }

        guard settings.rapidPurchaseAlertsEnabled, newEntries.contains(where: { $0.kind == .expense }) else { return }
        let since = now.addingTimeInterval(-36 * 3600)
        let expense = EntryKind.expense.rawValue
        let descriptor = FetchDescriptor<LedgerEntry>(predicate: #Predicate { $0.date >= since && $0.kindRaw == expense })
        let recent = ((try? context.fetch(descriptor)) ?? []).filter { !$0.isExcluded }

        let precise = recent.filter(\.hasPreciseTime).map(\.date)
        if AlertRules.hasRapidBurst(precise) {
            NotificationManager.shared.notifyRapidPurchases(
                on: now, message: "3 or more card purchases within 10 minutes. If these weren't you, contact your bank.")
        } else if let day = AlertRules.busyDays(recent.map(\.date)).last {
            NotificationManager.shared.notifyRapidPurchases(
                on: day, message: "An unusually high number of purchases were made. Review your recent activity.")
        }
    }
}
