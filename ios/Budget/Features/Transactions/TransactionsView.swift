import SwiftData
import SwiftUI

struct TransactionsView: View {
    @Environment(\.modelContext) private var context
    @Environment(BankSyncService.self) private var bankSync
    @Environment(AppSettings.self) private var settings
    @Query(sort: \LedgerEntry.date, order: .reverse) private var entries: [LedgerEntry]
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @State private var search = ""
    @State private var kindFilter: EntryKind?
    @State private var categoryFilter: UUID?
    @State private var editing: LedgerEntry?
    @State private var showAdd = false

    private struct DayGroup: Identifiable {
        let day: Date
        let entries: [LedgerEntry]
        var id: Date { day }
    }

    private var filtered: [LedgerEntry] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return entries.filter { entry in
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
        NavigationStack {
            List {
                if groups.isEmpty {
                    emptyState.listRowBackground(Color.clear)
                }
                ForEach(groups) { group in
                    Section {
                        ForEach(group.entries) { entry in
                            Button { editing = entry } label: { TransactionRow(entry: entry) }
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
            .navigationTitle("Activity")
            .searchable(text: $search, prompt: "Search merchants, notes, categories")
            .refreshable { await bankSync.sync(context: context) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { filterMenu }
            }
            .sheet(item: $editing) { TransactionEditorView(entry: $0) }
            .sheet(isPresented: $showAdd) { QuickAddView() }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if entries.isEmpty {
            ContentUnavailableView {
                Label("No transactions", systemImage: "list.bullet.rectangle")
            } description: {
                Text("Add one manually or connect an account to import them automatically.")
            } actions: {
                Button("Add a transaction") { showAdd = true }.buttonStyle(.borderedProminent)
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
            Image(systemName: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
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
                context.delete(entry)
                try? context.save()
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

struct TransactionRow: View {
    let entry: LedgerEntry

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
                if let account = entry.account {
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
