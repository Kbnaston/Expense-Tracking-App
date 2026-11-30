import SwiftData
import SwiftUI

/// Transactions grouped by day, with search and filters. Shows every transaction,
/// or, given an `account`, that account's details and its transactions.
/// Pushed inside a NavigationStack (it doesn't create its own).
struct TransactionsView: View {
    var account: Account? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(BankSyncService.self) private var bankSync
    @Environment(AppSettings.self) private var settings
    @Query(sort: \LedgerEntry.date, order: .reverse) private var entries: [LedgerEntry]
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @State private var search = ""
    @State private var kindFilter: EntryKind?
    @State private var categoryFilter: UUID?
    @State private var editing: LedgerEntry?
    @State private var showAdd = false
    @State private var editingAccount = false

    private struct DayGroup: Identifiable {
        let day: Date
        let entries: [LedgerEntry]
        var id: Date { day }
    }

    private var scoped: [LedgerEntry] {
        guard let account else { return entries }
        return entries.filter { $0.account?.id == account.id }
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

    private var groups: [DayGroup] {
        let calendar = Calendar.current
        return Dictionary(grouping: filtered, by: { calendar.startOfDay(for: $0.date) })
            .map { DayGroup(day: $0.key, entries: $0.value) }
            .sorted { $0.day > $1.day }
    }

    private var isFiltering: Bool { kindFilter != nil || categoryFilter != nil }

    var body: some View {
        List {
            if let account {
                Section { AccountSummary(account: account, entries: scoped) }
                    .listRowBackground(Theme.card)
            }
            if groups.isEmpty {
                emptyState.listRowBackground(Color.clear)
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.entries) { entry in
                        Button { editing = entry } label: { TransactionRow(entry: entry, showsAccount: account == nil) }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) { swipeActions(for: entry) }
                    }
                } header: {
                    HStack {
                        Text(group.day.formatted(.dateTime.weekday(.wide).month().day()))
                        Spacer()
                        let net = group.entries.reduce(Decimal.zero) { total, e in
                            guard !e.isExcluded else { return total }
                            return e.kind == .income ? total + e.amount : e.kind == .expense ? total - e.amount : total
                        }
                        Text(settings.format(net)).monospacedDigit()
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .themedListBackground()
        .navigationTitle(account?.name ?? "All transactions")
        .navigationBarTitleDisplayMode(account == nil ? .large : .inline)
        .searchable(text: $search, prompt: "Search merchants, notes, categories")
        .refreshable { await bankSync.sync(context: context) }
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

    @ViewBuilder
    private var emptyState: some View {
        if scoped.isEmpty {
            ContentUnavailableView {
                Label("No transactions", systemImage: "list.bullet.rectangle")
            } description: {
                Text(account == nil
                     ? "Add one with the + button, or connect a bank to import them automatically."
                     : "Transactions for this account will appear here.")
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
        if entry.isSynced {
            Button {
                entry.isExcluded.toggle()
                try? context.save()
            } label: {
                Label(entry.isExcluded ? "Include" : "Exclude", systemImage: entry.isExcluded ? "eye" : "eye.slash")
            }
            .tint(.indigo)
        } else {
            Button(role: .destructive) {
                AccountBalance.apply(entry, reversing: true)
                context.delete(entry)
                try? context.save()
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

/// Balance and this month's money in and out for one account.
private struct AccountSummary: View {
    let account: Account
    let entries: [LedgerEntry]
    @Environment(AppSettings.self) private var settings

    private var thisMonth: [LedgerEntry] {
        let interval = MonthRange.interval(containing: .now)
        return entries.filter { $0.date >= interval.start && $0.date < interval.end && !$0.isExcluded }
    }
    private var moneyIn: Decimal { thisMonth.filter { $0.kind == .income }.reduce(0) { $0 + $1.amount } }
    private var moneyOut: Decimal { thisMonth.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amount } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                CategoryIcon(symbol: account.kind.symbol, colorHex: account.kind.isLiability ? "#FF453A" : "#118896", size: 44)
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
                if let available = account.availableBalance, available != account.balance {
                    Text("\(settings.format(available)) available").font(.footnote).foregroundStyle(.secondary)
                }
                if account.isLinked, let synced = account.lastSynced {
                    Text("Updated \(synced.formatted(.relative(presentation: .named)))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                flow("In this month", moneyIn, color: Theme.positive)
                flow("Out this month", moneyOut, color: .primary)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func flow(_ title: String, _ amount: Decimal, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            MoneyText(amount: amount).font(.subheadline.weight(.semibold)).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                    if entry.isPending { Text("· Pending").italic() }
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
