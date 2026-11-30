import SwiftData
import SwiftUI

struct BillsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(sort: \Bill.nextDueDate) private var bills: [Bill]
    @State private var editing: Bill?
    @State private var showAdd = false
    @State private var payingBill: Bill?

    private var overdue: [Bill] { bills.filter { BillSchedule.daysUntil($0.nextDueDate) < 0 } }
    private var thisWeek: [Bill] { bills.filter { (0...7).contains(BillSchedule.daysUntil($0.nextDueDate)) } }
    private var later: [Bill] { bills.filter { BillSchedule.daysUntil($0.nextDueDate) > 7 } }
    private var monthlyTotal: Decimal { bills.reduce(0) { $0 + $1.monthlyCost } }
    private var subscriptions: [Bill] { bills.filter(\.isSubscription) }

    var body: some View {
        NavigationStack {
            List {
                if bills.isEmpty {
                    ContentUnavailableView {
                        Label("No bills yet", systemImage: "calendar.badge.clock")
                    } description: {
                        Text("Add rent, utilities and subscriptions to get reminders before they're due.")
                    } actions: {
                        Button("Add a Bill") { showAdd = true }.buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        summary
                    }
                    section("Overdue", overdue)
                    section("Due in the next 7 days", thisWeek)
                    section("Later", later)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Bills")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .accessibilityLabel("Add bill")
                }
            }
            .sheet(item: $editing) { BillEditorView(bill: $0) }
            .sheet(isPresented: $showAdd) { BillEditorView(bill: nil) }
            .confirmationDialog("Mark \(payingBill?.name ?? "bill") as paid?", isPresented: Binding(
                get: { payingBill != nil }, set: { if !$0 { payingBill = nil } }), titleVisibility: .visible) {
                Button("Paid — add as expense") { if let payingBill { markPaid(payingBill, logExpense: true) } }
                Button("Paid — don't add expense") { if let payingBill { markPaid(payingBill, logExpense: false) } }
            } message: {
                Text("Choose \"don't add\" if your bank account is connected and will import this payment.")
            }
        }
    }

    private var summary: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recurring per month").font(.subheadline).foregroundStyle(.secondary)
                MoneyText(amount: monthlyTotal).font(.title2.bold())
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("Subscriptions").font(.subheadline).foregroundStyle(.secondary)
                Text("\(subscriptions.count) · \(settings.format(subscriptions.reduce(0) { $0 + $1.monthlyCost }))/mo")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [Bill]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { bill in
                    Button { editing = bill } label: { BillRow(bill: bill) }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .leading) {
                            Button { payingBill = bill } label: { Label("Paid", systemImage: "checkmark.circle") }
                                .tint(.green)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { delete(bill) } label: { Label("Delete", systemImage: "trash") }
                        }
                }
            }
        }
    }

    private func markPaid(_ bill: Bill, logExpense: Bool) {
        if logExpense {
            let entry = LedgerEntry(amount: bill.amount, kind: .expense, date: .now, merchant: bill.name,
                                    note: "Bill payment", currencyCode: settings.currencyCode)
            context.insert(entry)
            entry.category = bill.category
        }
        // Advance past today so an overdue bill doesn't stay overdue.
        var next = BillSchedule.advance(bill.nextDueDate, by: bill.frequency)
        while BillSchedule.daysUntil(next) < 0 { next = BillSchedule.advance(next, by: bill.frequency) }
        bill.nextDueDate = next
        try? context.save()
        NotificationManager.shared.scheduleReminder(for: bill)
        if logExpense { BudgetAlertEngine.evaluate(context: context) }
        payingBill = nil
    }

    private func delete(_ bill: Bill) {
        NotificationManager.shared.cancelReminder(for: bill.id)
        context.delete(bill)
        try? context.save()
    }
}

struct BillRow: View {
    let bill: Bill

    private var dueText: (String, Color) {
        let days = BillSchedule.daysUntil(bill.nextDueDate)
        switch days {
        case ..<0: return ("Overdue by \(-days) day\(days == -1 ? "" : "s")", Theme.negative)
        case 0: return ("Due today", Theme.warning)
        case 1: return ("Due tomorrow", Theme.warning)
        case 2...7: return ("Due in \(days) days", .secondary)
        default: return ("Due \(bill.nextDueDate.formatted(.dateTime.month(.abbreviated).day()))", .secondary)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            if let category = bill.category {
                CategoryIcon(category: category)
            } else {
                CategoryIcon(symbol: bill.isSubscription ? "repeat" : "calendar", colorHex: "#8E8E93")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(bill.name).font(.body.weight(.medium)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(dueText.0).foregroundStyle(dueText.1)
                    if bill.isAutoPay { Badge(text: "Autopay", color: .blue) }
                    if bill.isSubscription { Badge(text: "Subscription", color: .purple) }
                }
                .font(.caption)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                MoneyText(amount: bill.amount).font(.body.weight(.semibold))
                Text(bill.frequency.label).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
