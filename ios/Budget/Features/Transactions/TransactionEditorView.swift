import SwiftData
import SwiftUI

struct TransactionEditorView: View {
    let entry: LedgerEntry?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @Query(sort: \Account.name) private var accounts: [Account]

    @State private var amount: Decimal = 0
    @State private var kind: EntryKind = .expense
    @State private var merchant = ""
    @State private var categoryID: UUID?
    @State private var accountID: UUID?
    @State private var date = Date.now
    @State private var note = ""
    @State private var isExcluded = false
    @State private var confirmDelete = false

    private var isSynced: Bool { entry?.isSynced ?? false }
    private var trimmedMerchant: String { merchant.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { amount > 0 && !trimmedMerchant.isEmpty && trimmedMerchant.count <= 120 }

    private var visibleCategories: [BudgetCategory] {
        switch kind {
        case .income: categories.filter(\.isIncome)
        case .expense: categories.filter { !$0.isIncome }
        case .transfer: categories
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if isSynced {
                        LabeledContent("Amount") { MoneyText(amount: amount, kind: kind) }
                        LabeledContent("Description", value: merchant)
                    } else {
                        Picker("Type", selection: $kind) {
                            ForEach(EntryKind.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        CurrencyField(title: "Amount", value: $amount, currencyCode: settings.currencyCode)
                            .font(.title2.weight(.semibold))
                        TextField("Merchant or description", text: $merchant)
                            .textInputAutocapitalization(.words)
                    }
                }

                Section {
                    Picker("Category", selection: $categoryID) {
                        Text("Uncategorized").tag(UUID?.none)
                        ForEach(visibleCategories) { Label($0.name, systemImage: $0.symbol).tag(Optional($0.id)) }
                    }
                    if isSynced {
                        LabeledContent("Account", value: entry?.account?.displayName ?? "—")
                        LabeledContent("Date", value: date.formatted(date: .abbreviated, time: entry?.hasPreciseTime == true ? .shortened : .omitted))
                    } else {
                        Picker("Account", selection: $accountID) {
                            Text("None").tag(UUID?.none)
                            ForEach(accounts) { Text($0.displayName).tag(Optional($0.id)) }
                        }
                        DatePicker("Date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    }
                }

                Section {
                    TextField("Note", text: $note, axis: .vertical).lineLimit(1...4)
                    Toggle("Exclude from budgets", isOn: $isExcluded)
                } footer: {
                    if isSynced {
                        Text("Imported from your bank. Amount, description and date come from your institution\(entry?.isPending == true ? " and may change while pending" : "").")
                    } else {
                        Text("Excluded transactions are kept but don't count toward budgets or totals.")
                    }
                }

                if entry != nil && !isSynced {
                    Section {
                        Button("Delete Transaction", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(entry == nil ? "New Transaction" : "Transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
            }
            .onAppear(perform: load)
            .onChange(of: kind) { _, newKind in
                if let selected = categories.first(where: { $0.id == categoryID }),
                   newKind != .transfer, selected.isIncome != (newKind == .income) {
                    categoryID = nil
                }
            }
            .confirmationDialog("Delete this transaction?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let entry {
                        AccountBalance.apply(entry, reversing: true)
                        context.delete(entry)
                    }
                    try? context.save()
                    dismiss()
                }
            }
        }
    }

    private func load() {
        guard let entry else { return }
        amount = entry.amount
        kind = entry.kind
        merchant = entry.merchant
        categoryID = entry.category?.id
        accountID = entry.account?.id
        date = entry.date
        note = entry.note
        isExcluded = entry.isExcluded
    }

    private func save() {
        let target: LedgerEntry
        if let entry {
            target = entry
            // Undo the old effect on its account; the new one is applied below.
            AccountBalance.apply(entry, reversing: true)
        } else {
            target = LedgerEntry(amount: amount, kind: kind, date: date, merchant: trimmedMerchant, currencyCode: settings.currencyCode)
            context.insert(target)
        }
        if !target.isSynced {
            target.amount = amount
            target.kind = kind
            target.merchant = trimmedMerchant
            target.date = date
            target.hasPreciseTime = true
            target.account = accounts.first { $0.id == accountID }
        }
        let category = categories.first { $0.id == categoryID }
        if target.category?.id != category?.id { target.userCategorized = true }
        target.category = category
        target.note = String(note.prefix(500))
        target.isExcluded = isExcluded
        AccountBalance.apply(target)
        try? context.save()
        BudgetAlertEngine.evaluate(context: context, newEntries: entry == nil ? [target] : [])
        dismiss()
    }
}
