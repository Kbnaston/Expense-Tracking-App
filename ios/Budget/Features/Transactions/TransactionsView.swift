import SwiftData
import SwiftUI

/// Transactions grouped by month and then by day, with search and filters. Shows every
/// transaction; given an `account`, that account's details and its transactions; given a
/// `month`, just that month's transactions.
/// Pushed inside a NavigationStack (it doesn't create its own).
struct TransactionsView: View {
    var account: Account? = nil
    /// The month on show when opened for one month; the arrows change it.
    @State private var month: Date?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Query(sort: \LedgerEntry.date, order: .reverse) private var entries: [LedgerEntry]
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @State private var search = ""
    @State private var kindFilter: EntryKind?
    @State private var categoryFilter: UUID?
    @State private var editing: LedgerEntry?
    @State private var showAdd = false
    @State private var editingAccount = false

    init(account: Account? = nil, month: Date? = nil) {
        self.account = account
        // An account's page shows one month at a time, starting with this one.
        _month = State(initialValue: month ?? (account != nil ? .now : nil))
    }

    private struct DayGroup: Identifiable {
        let day: Date
        let entries: [LedgerEntry]
        var id: Date { day }
    }

    private struct MonthGroup: Identifiable {
        let month: Date
        let days: [DayGroup]
        var id: String { "month-\(month.timeIntervalSince1970)" }
        var all: [LedgerEntry] { days.flatMap(\.entries) }
        var spent: Decimal { all.filter { $0.kind == .expense && !$0.isExcluded }.reduce(0) { $0 + $1.amount } }
        var income: Decimal { all.filter { $0.kind == .income && !$0.isExcluded }.reduce(0) { $0 + $1.amount } }
    }

    private var scoped: [LedgerEntry] {
        var result = entries
        if let account { result = result.filter { $0.account?.id == account.id } }
        if let month {
            let range = MonthRange.interval(containing: month)
            result = result.filter { $0.date >= range.start && $0.date < range.end }
        }
        return result
    }

    private var filtered: [LedgerEntry] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return scoped.filter { entry in
            if let kindFilter, entry.kind != kindFilter { return false }
            if let categoryFilter, entry.category?.id != categoryFilter { return false }
            guard !query.isEmpty else { return true }
            return entry.merchant.localizedCaseInsensitiveContains(query)
                || entry.note.localizedCaseInsensitiveContains(query)
                || (entry.category?.name.localizedCaseInsensitiveContains(query) ?? false)
                || (entry.account?.name.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var groups: [MonthGroup] {
        let calendar = Calendar.current
        let days = Dictionary(grouping: filtered, by: { calendar.startOfDay(for: $0.date) })
            .map { DayGroup(day: $0.key, entries: $0.value) }
        return Dictionary(grouping: days, by: { MonthRange.interval(containing: $0.day).start })
            .map { MonthGroup(month: $0.key, days: $0.value.sorted { $0.day > $1.day }) }
            .sorted { $0.month > $1.month }
    }

    private var title: String {
        if let account { return account.name }
        if month != nil, account == nil { return "Transactions" }
        return "All transactions"
    }

    private var isFiltering: Bool { kindFilter != nil || categoryFilter != nil }

    var body: some View {
        ScrollViewReader { proxy in
            list
                .toolbar {
                    if month == nil, groups.count > 1 {
                        ToolbarItem(placement: .topBarTrailing) { jumpMenu(proxy) }
                    }
                }
        }
    }

    private var list: some View {
        List {
            if let account {
                Section { AccountSummary(account: account, entries: scoped) }
                    .listRowBackground(Theme.card)
            }
            if let month {
                // One month at a time: the card has arrows to move between months.
                Section {
                    monthSwitcher(month)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
                }
            }
            if groups.isEmpty {
                emptyState.listRowBackground(Color.clear)
            }
            ForEach(groups) { group in
                if month == nil {
                    Section {
                        monthHeader(group)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
                    }
                    .id(group.id)
                }
                ForEach(group.days) { day in
                    Section {
                        ForEach(day.entries) { entry in
                            Button { editing = entry } label: { TransactionRow(entry: entry, showsAccount: account == nil) }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .trailing) { swipeActions(for: entry) }
                        }
                    } header: {
                        HStack {
                            Text(day.day.formatted(.dateTime.weekday(.wide).day()))
                            Spacer()
                            let net = day.entries.reduce(Decimal.zero) { total, e in
                                guard !e.isExcluded else { return total }
                                return e.kind == .income ? total + e.amount : e.kind == .expense ? total - e.amount : total
                            }
                            Text(settings.format(net)).monospacedDigit()
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .themedListBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(account == nil ? .large : .inline)
        .searchable(text: $search, prompt: "Search merchants, notes, categories")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { filterMenu }
            if account != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { editingAccount = true }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let account {
                Button { showAdd = true } label: {
                    Label("Add to \(account.name)", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
        }
        .sheet(item: $editing) { TransactionEditorView(entry: $0) }
        .sheet(isPresented: $showAdd) { QuickAddView(account: account) }
        .sheet(isPresented: $editingAccount) {
            if let account {
                AccountEditorView(account: account, onDelete: { dismiss() })
            }
        }
    }

    /// The month's name with what went out and came in, in a tinted card.
    private func monthHeader(_ group: MonthGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group.month.formatted(.dateTime.month(.wide).year()))
                .font(.title3.bold())
            totals(spent: group.spent, income: group.income, count: group.all.count)
        }
        .card(padding: 14, tint: account?.color ?? Theme.accent)
        .accessibilityElement(children: .combine)
    }

    /// The single-month card: arrows either side of the month name, then its totals.
    private func monthSwitcher(_ shown: Date) -> some View {
        let all = filtered
        let spent = all.filter { $0.kind == .expense && !$0.isExcluded }.reduce(Decimal.zero) { $0 + $1.amount }
        let income = all.filter { $0.kind == .income && !$0.isExcluded }.reduce(Decimal.zero) { $0 + $1.amount }
        let isCurrent = Calendar.current.isDate(shown, equalTo: .now, toGranularity: .month)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { shift(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 36, height: 36).background(Theme.subtleFill, in: Circle())
                }
                .accessibilityLabel("Previous month")
                Spacer()
                Text(shown.formatted(.dateTime.month(.wide).year()))
                    .font(.title3.bold())
                    .contentTransition(.numericText())
                Spacer()
                Button { shift(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 36, height: 36).background(Theme.subtleFill, in: Circle())
                }
                .disabled(isCurrent)
                .opacity(isCurrent ? 0.35 : 1)
                .accessibilityLabel("Next month")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .buttonStyle(.plain)
            totals(spent: spent, income: income, count: all.count)
        }
        .card(padding: 14, tint: account?.color ?? Theme.accent)
    }

    private func shift(_ months: Int) {
        guard let current = month, let next = Calendar.current.date(byAdding: .month, value: months, to: current) else { return }
        withAnimation(.snappy) { month = next }
    }

    private func totals(spent: Decimal, income: Decimal, count: Int) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Spent").font(.caption).foregroundStyle(.secondary)
                MoneyText(amount: spent).font(.headline)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Income").font(.caption).foregroundStyle(.secondary)
                MoneyText(amount: income).font(.headline).foregroundStyle(Theme.positive)
            }
            Spacer()
            Text("\(count) item\(count == 1 ? "" : "s")")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func jumpMenu(_ proxy: ScrollViewProxy) -> some View {
        Menu {
            ForEach(groups) { group in
                Button(group.month.formatted(.dateTime.month(.wide).year())) {
                    withAnimation { proxy.scrollTo(group.id, anchor: .top) }
                }
            }
        } label: {
            Image(systemName: "calendar")
        }
        .accessibilityLabel("Jump to month")
    }

    @ViewBuilder
    private var emptyState: some View {
        if scoped.isEmpty {
            ContentUnavailableView {
                Label("No transactions", systemImage: "list.bullet.rectangle")
            } description: {
                Text(account == nil
                     ? "Add one with the + button."
                     : "Transactions you add to this account will appear here.")
            }
        } else {
            ContentUnavailableView.search(text: search)
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Type", selection: $kindFilter) {
                Text("All types").tag(EntryKind?.none)
                ForEach(EntryKind.allCases) { Text($0.label).tag(Optional($0)) }
            }
            Picker("Category", selection: $categoryFilter) {
                Text("All categories").tag(UUID?.none)
                ForEach(categories) { Label($0.name, systemImage: $0.symbol).tag(Optional($0.id)) }
            }
            if isFiltering {
                Button("Clear filters", role: .destructive) {
                    kindFilter = nil
                    categoryFilter = nil
                }
            }
        } label: {
            Image(systemName: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .accessibilityLabel("Filter")
    }

    @ViewBuilder
    private func swipeActions(for entry: LedgerEntry) -> some View {
        Button(role: .destructive) {
            AccountBalance.apply(entry, reversing: true)
            context.delete(entry)
            try? context.save()
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}

/// The account's name, bank and balance at the top of its page.
private struct AccountSummary: View {
    let account: Account
    let entries: [LedgerEntry]
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AccountBadge(account: account, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.displayName).font(.headline)
                        if settings.mainAccountID == account.id { MainBadge() }
                    }
                    Text([account.institution, account.kind.label].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(account.kind.isLiability ? "Amount owed" : "Balance").font(.subheadline).foregroundStyle(.secondary)
                MoneyText(amount: account.balance)
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
            }
        }
        .padding(.vertical, 6)
    }
}

struct TransactionRow: View {
    let entry: LedgerEntry
    /// Hide the account name when the list is already for one account.
    var showsAccount = true

    var body: some View {
        HStack(spacing: 12) {
            if entry.kind == .transfer {
                CategoryIcon(symbol: "arrow.left.arrow.right", colorHex: "#8E8E93")
            } else {
                CategoryIcon(category: entry.category)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.merchant)
                    .font(.body)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    // Quick Add names entries after their category; show the date instead of repeating it.
                    if let name = entry.category?.name, name != entry.merchant {
                        Text(name)
                    } else if entry.category == nil {
                        Text(entry.kind == .transfer ? "Transfer" : "Uncategorized")
                    } else {
                        Text(entry.date.formatted(.dateTime.month().day()))
                    }
                    if entry.isExcluded { Image(systemName: "eye.slash").accessibilityLabel("Excluded") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                MoneyText(amount: entry.amount, kind: entry.kind)
                    .font(.body.weight(.medium))
                if showsAccount, let account = entry.account {
                    Text(account.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
        .opacity(entry.isExcluded ? 0.55 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
