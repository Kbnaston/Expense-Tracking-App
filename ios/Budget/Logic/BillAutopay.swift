import Foundation
import SwiftData

/// Takes autopay bills out of their account when they fall due: each due date becomes an
/// expense on that account (so its balance drops) and the bill moves on to its next date.
enum BillAutopay {
    /// The due dates that have arrived, oldest first, and the next date still to come.
    /// Capped so a bill left untouched for years can't add hundreds of entries at once.
    static func dueDates(from first: Date, frequency: BillFrequency, now: Date = .now,
                         calendar: Calendar = .current, limit: Int = 24) -> (due: [Date], next: Date) {
        let today = calendar.startOfDay(for: now)
        var date = first
        var due: [Date] = []
        while calendar.startOfDay(for: date) <= today && due.count < limit {
            due.append(date)
            date = BillSchedule.advance(date, by: frequency, calendar: calendar)
        }
        return (due, date)
    }

    /// Pays every autopay bill that's due. Returns the new expense entries.
    @MainActor
    @discardableResult
    static func run(context: ModelContext, now: Date = .now, calendar: Calendar = .current) -> [LedgerEntry] {
        let bills = (try? context.fetch(FetchDescriptor<Bill>())) ?? []
        var added: [LedgerEntry] = []
        var paidBy: [UUID: String] = [:]
        for bill in bills where bill.isAutoPay {
            guard let account = bill.payFrom else { continue }
            let (due, next) = dueDates(from: bill.nextDueDate, frequency: bill.frequency, now: now, calendar: calendar)
            guard !due.isEmpty else { continue }
            for date in due {
                let entry = LedgerEntry(amount: bill.amount, kind: .expense, date: date, merchant: bill.name,
                                        note: "Paid automatically", currencyCode: account.currencyCode, hasPreciseTime: false)
                context.insert(entry)
                entry.category = bill.category
                entry.account = account
                AccountBalance.apply(entry)
                added.append(entry)
                paidBy[entry.id] = bill.isSubscription ? "\(bill.name) renewed" : "\(bill.name) was paid automatically"
            }
            bill.nextDueDate = next
        }
        if !added.isEmpty {
            try? context.save()
            for bill in bills where bill.isAutoPay && bill.payFrom != nil {
                NotificationManager.shared.scheduleReminder(for: bill)
            }
            for entry in added {
                NotificationManager.shared.notifyDeduction(entry: entry, source: paidBy[entry.id] ?? entry.merchant)
            }
        }
        return added
    }
}
