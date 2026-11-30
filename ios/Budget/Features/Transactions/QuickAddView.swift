import SwiftData
import SwiftUI

/// The fast way to log money: type the amount, tap a category, tap Add.
/// Date, account and description are tucked behind "Details".
struct QuickAddView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @Query(sort: \Account.name) private var accounts: [Account]
    @Query private var recentEntries: [LedgerEntry]

    @State private var kind: EntryKind = .expense
    @State private var amountText = ""
    @State private var categoryID: UUID?
    @State private var showAllCategories = false
    @State private var showDetails = false
    @State private var merchant = ""
    @State private var date = Date.now
    @State private var accountID: UUID?
    @State private var saved = false
    @FocusState private var amountFocused: Bool

    private static let collapsedCount = 7
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    /// Set when opened from an account's page; otherwise the main account is used.
    private let presetAccountID: UUID?

    /// Adding from an account's page puts the transaction in that account.
    init(account: Account? = nil) {
        presetAccountID = account?.id
        _accountID = State(initialValue: account?.id)
        // Recent history decides which categories show first.
        let cutoff = Calendar.current.date(byAdding: .day, value: -90, to: .now) ?? .distantPast
        _recentEntries = Query(filter: #Predicate<LedgerEntry> { $0.date >= cutoff })
    }

    // MARK: Derived

    private var amount: Decimal {
        let normalized = amountText.replacingOccurrences(of: ",", with: ".")
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) ?? 0
    }

    private var canSave: Bool { amount > 0 && amount < 100_000_000 }

    /// Categories for this type, most-used first.
    private var rankedCategories: [BudgetCategory] {
        let usage = Dictionary(grouping: recentEntries.compactMap(\.category?.id), by: { $0 }).mapValues(\.count)
        return categories
            .filter { kind == .income ? $0.isIncome : !$0.isIncome }
            .sorted { a, b in
                let (ua, ub) = (usage[a.id] ?? 0, usage[b.id] ?? 0)
                return ua != ub ? ua > ub : a.sortOrder < b.sortOrder
            }
    }

    private var visibleCategories: [BudgetCategory] {
        let all = rankedCategories
        return showAllCategories || all.count <= Self.collapsedCount + 1 ? all : Array(all.prefix(Self.collapsedCount))
    }

    private var hasMore: Bool { rankedCategories.count > Self.collapsedCount + 1 }

    private var selectedAccount: Account? { accounts.first { $0.id == accountID } }

    private var detailsSummary: String {
        let day = Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.month().day())
        let parts = [day, merchant.isEmpty ? nil : merchant].compactMap { $0 }
        return parts.joined(separator: " · ")
    }

    // MARK: View

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Picker("Type", selection: $kind) {
                        Text("Expense").tag(EntryKind.expense)
                        Text("Income").tag(EntryKind.income)
                    }
                    .pickerStyle(.segmented)

                    amountField

                    Button {
                        withAnimation(.snappy) { showDetails.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text(detailsSummary)
                            Image(systemName: showDetails ? "chevron.up" : "chevron.down").font(.caption2.weight(.semibold))
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Details: \(detailsSummary)")
                    .accessibilityHint(showDetails ? "Hides date and description" : "Shows date and description")

                    if showDetails { details.transition(.opacity.combined(with: .move(edge: .top))) }

                    if !accounts.isEmpty { accountPicker }

                    categoryGrid
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.never)
            .background(Theme.card)
            .navigationTitle(kind == .income ? "New income" : "New expense")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: save).bold().disabled(!canSave)
                }
            }
            .onAppear {
                if presetAccountID == nil, let main = settings.mainAccountID, accounts.contains(where: { $0.id == main }) {
                    accountID = main
                }
                amountFocused = true
            }
            .onChange(of: kind) {
                if let selected = categories.first(where: { $0.id == categoryID }), selected.isIncome != (kind == .income) {
                    categoryID = nil
                }
                if kind == .income, categoryID == nil { categoryID = rankedCategories.first?.id }
            }
            .onChange(of: amountText) { _, newValue in
                let cleaned = Self.sanitize(newValue)
                if cleaned != newValue { amountText = cleaned }
            }
            .sensoryFeedback(.success, trigger: saved)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var amountField: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(CurrencyInfo.symbol(for: settings.currencyCode))
                .foregroundStyle(amountText.isEmpty ? .tertiary : .secondary)
            TextField("0", text: $amountText)
                .keyboardType(.decimalPad)
                .focused($amountFocused)
                .fixedSize()
                .tint(Theme.accent)
                .accessibilityLabel("Amount")
        }
        .font(.system(size: 52, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .contentShape(Rectangle())
        .onTapGesture { amountFocused = true }
    }

    private var details: some View {
        VStack(spacing: 0) {
            TextField(kind == .income ? "From (optional)" : "Where? (optional)", text: $merchant)
                .textInputAutocapitalization(.words)
                .padding(.vertical, 12)
            Divider()
            DatePicker("Date", selection: $date, in: ...Date.now.addingTimeInterval(86_400 * 365), displayedComponents: [.date])
                .padding(.vertical, 6)
        }
        .padding(.horizontal, 14)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Main account first, then the rest.
    private var orderedAccounts: [Account] {
        accounts.sorted { a, b in
            let mainA = a.id == settings.mainAccountID, mainB = b.id == settings.mainAccountID
            if mainA != mainB { return mainA }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Optional: which account the money leaves (expense) or goes into (income).
    private var accountPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kind == .income ? "Add to" : "Pay from")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    accountChip(title: "None", symbol: nil, selected: accountID == nil) { accountID = nil }
                    ForEach(orderedAccounts) { account in
                        accountChip(title: account.name, symbol: account.kind.symbol, selected: accountID == account.id) {
                            accountID = account.id
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            if let account = selectedAccount, !account.isLinked {
                let after = account.balance + AccountBalance.delta(kind: kind, amount: amount, account: account)
                Text("\(account.name) will be \(settings.format(after))\(account.kind.isLiability ? " owed" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
    }

    private func accountChip(title: String, symbol: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.caption) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.subtleFill), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var categoryGrid: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(visibleCategories) { category in
                let selected = category.id == categoryID
                Button {
                    categoryID = selected ? nil : category.id
                } label: {
                    VStack(spacing: 6) {
                        CategoryIcon(category: category, size: 50, filled: selected)
                        Text(category.name)
                            .font(.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(selected ? Theme.accent : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if hasMore {
                Button {
                    withAnimation(.snappy) { showAllCategories.toggle() }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: showAllCategories ? "chevron.up" : "ellipsis")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 50, height: 50)
                            .background(Theme.subtleFill, in: Circle())
                        Text(showAllCategories ? "Less" : "More").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showAllCategories ? "Show fewer categories" : "Show all categories")
            }
        }
    }

    // MARK: Actions

    /// Keeps the amount to digits and one decimal separator with at most two decimals.
    static func sanitize(_ text: String) -> String {
        var result = ""
        var seenSeparator = false
        var decimals = 0
        for character in text {
            if character.isNumber {
                if seenSeparator {
                    guard decimals < 2 else { continue }
                    decimals += 1
                }
                result.append(character)
            } else if (character == "." || character == ","), !seenSeparator {
                seenSeparator = true
                result.append(result.isEmpty ? "0." : ".")
            }
        }
        return String(result.prefix(12))
    }

    private func save() {
        guard canSave else { return }
        let category = categories.first { $0.id == categoryID }
        let trimmed = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = !trimmed.isEmpty ? trimmed : category?.name ?? (kind == .income ? "Income" : "Expense")
        let entry = LedgerEntry(amount: amount, kind: kind, date: date, merchant: String(name.prefix(120)),
                                currencyCode: settings.currencyCode)
        entry.hasPreciseTime = Calendar.current.isDateInToday(date)
        entry.category = category
        entry.userCategorized = category != nil
        entry.account = selectedAccount
        context.insert(entry)
        AccountBalance.apply(entry)
        try? context.save()
        BudgetAlertEngine.evaluate(context: context, newEntries: [entry])
        saved.toggle()
        dismiss()
    }
}
