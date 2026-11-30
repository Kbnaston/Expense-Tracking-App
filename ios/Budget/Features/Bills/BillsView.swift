import SwiftData
import SwiftUI

struct BillsView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", bills = "Bills", subscriptions = "Subscriptions"
        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(sort: \Bill.nextDueDate) private var allBills: [Bill]
    @Query(InsightsView.recentEntries) private var entries: [LedgerEntry]
    @Query private var categories: [BudgetCategory]
    @State private var filter: Filter = .all
    @State private var editing: Bill?
    @State private var showAdd = false
    @State private var payingBill: Bill?

    private var regular: [Bill] { allBills.filter { !$0.isSubscription } }
    private var subscriptions: [Bill] { allBills.filter(\.isSubscription) }
    private var bills: [Bill] {
        switch filter {
        case .all: allBills
        case .bills: regular
        case .subscriptions: subscriptions
        }
    }

    private var overdue: [Bill] { bills.filter { BillSchedule.daysUntil($0.nextDueDate) < 0 } }
    private var thisWeek: [Bill] { bills.filter { (0...7).contains(BillSchedule.daysUntil($0.nextDueDate)) } }
    private var later: [Bill] { bills.filter { BillSchedule.daysUntil($0.nextDueDate) > 7 } }

    /// Subscriptions matched against the user's transactions: price rises, double charges, and
    /// repeating charges that aren't in Bills yet.
    private var report: Insights.SubscriptionReport {
        let txns = entries.map(Insights.Txn.init)
        return Insights.subscriptions(bills: allBills.map(Insights.BillInfo.init), recurring: Insights.recurring(txns))
    }

    var body: some View {
        let report = report
        let found = report.items.filter { $0.untracked && !settings.hiddenTips.contains("detected-\($0.key)") }
        List {
            if allBills.isEmpty && found.isEmpty {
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
                    HStack(spacing: 12) {
                        totalTile(.bills, title: "Bills", items: regular)
                        totalTile(.subscriptions, title: "Subscriptions", items: subscriptions)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text(filter == .all ? "Tap a total to show only those." : "Showing \(filter.rawValue.lowercased()) only. Tap again to show all.")
                }
                if filter == .subscriptions && !found.isEmpty { foundSection(found) }
                if bills.isEmpty {
                    Text(filter == .subscriptions
                         ? "No subscriptions yet. Turn on \"Subscription\" when adding a bill like a streaming service or gym."
                         : "No bills yet. Tap + to add rent, utilities or a loan payment.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                let flags = Dictionary(report.items.compactMap { item in item.billID.map { ($0, item) } }, uniquingKeysWith: { a, _ in a })
                section("Overdue", overdue, flags: flags)
                section("Due in the next 7 days", thisWeek, flags: flags)
                section("Later", later, flags: flags)
            }
        }
        .listStyle(.insetGrouped)
        .themedListBackground()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true } label: { Image(systemName: "plus") }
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
            Text("Choose \"don't add\" if you've already logged this payment yourself.")
        }
    }

    private func total(_ items: [Bill]) -> Decimal { items.reduce(0) { $0 + $1.monthlyCost } }

    /// A monthly total that doubles as a filter: tap to show only those, tap again for everything.
    private func totalTile(_ kind: Filter, title: String, items: [Bill]) -> some View {
        let selected = filter == kind
        let tint = kind == .subscriptions ? Color(hex: "#8E3FB0") : Theme.accent
        return Button {
            withAnimation(.snappy) { filter = selected ? .all : kind }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label("\(title) · \(items.count)", systemImage: kind == .subscriptions ? "repeat" : "doc.text.fill")
                    .font(.subheadline).foregroundStyle(tint)
                MoneyText(amount: total(items)).font(.title3.bold())
                Text(selected ? "a month · \(settings.format(total(items) * 12)) a year" : "a month")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(selected ? 0.32 : 0.22), tint.opacity(0.08)], startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(tint.opacity(selected ? 1 : 0.5), lineWidth: selected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? "Shows all bills" : "Shows only \(title.lowercased())")
    }

    private func foundSection(_ found: [Insights.SubscriptionReport.Item]) -> some View {
        Section {
            ForEach(found) { item in
                HStack(spacing: 12) {
                    CategoryIcon(symbol: "sparkle.magnifyingglass", colorHex: "#8E8E93")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                        Text("About \(settings.format(item.monthlyCost)) a month").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Add") { track(item) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
                .swipeActions(edge: .trailing) {
                    Button { hide(item) } label: { Label("Not a subscription", systemImage: "eye.slash") }
                }
            }
        } header: {
            Text("Found in your spending")
        } footer: {
            Text("These charges repeat at the same price. Add them to get reminders, or swipe left if they aren't subscriptions.")
        }
    }

    /// Adds a repeating charge found in transactions to Bills as a subscription.
    private func track(_ item: Insights.SubscriptionReport.Item) {
        let bill = Bill(name: item.name, amount: item.monthlyCost, nextDueDate: item.nextDue ?? .now, frequency: .monthly,
                        isSubscription: true)
        bill.category = categories.first { $0.key == "subscriptions" }
        context.insert(bill)
        try? context.save()
        if settings.billRemindersEnabled { NotificationManager.shared.scheduleReminder(for: bill) }
    }

    private func hide(_ item: Insights.SubscriptionReport.Item) {
        withAnimation { _ = settings.hiddenTips.insert("detected-\(item.key)") }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [Bill], flags: [UUID: Insights.SubscriptionReport.Item]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { bill in
                    Button { editing = bill } label: { BillRow(bill: bill, flag: flags[bill.id]) }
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
    /// What Pebble noticed in this bill's charges, if anything.
    var flag: Insights.SubscriptionReport.Item? = nil
    @Environment(AppSettings.self) private var settings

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

    private func dueLine(autopay: Bool, subscription: Bool) -> some View {
        HStack(spacing: 6) {
            Text(dueText.0).foregroundStyle(dueText.1).lineLimit(1).fixedSize()
            if autopay { Badge(text: "Autopay", color: .blue) }
            if subscription { Badge(text: "Subscription", color: .purple) }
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
                // Drop badges when space is tight so the due date always reads in full.
                ViewThatFits(in: .horizontal) {
                    dueLine(autopay: bill.isAutoPay, subscription: bill.isSubscription)
                    dueLine(autopay: bill.isAutoPay, subscription: false)
                    dueLine(autopay: false, subscription: false)
                }
                .font(.caption)
                if let increase = flag?.priceIncrease {
                    Badge(text: "Price up \(settings.format(increase))", color: Theme.warning)
                } else if flag?.chargedTwice == true {
                    Badge(text: "Charged twice, check for a duplicate", color: Theme.negative)
                }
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
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
