import SwiftData
import SwiftUI

struct CategoryEditorView: View {
    let category: BudgetCategory?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query private var allCategories: [BudgetCategory]

    @State private var name = ""
    @State private var symbol = "tag.fill"
    @State private var colorHex = DefaultData.palette[0]
    @State private var hasLimit = true
    @State private var limit: Decimal = 0
    @State private var isIncome = false
    @State private var confirmDelete = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedName.isEmpty && trimmedName.count <= 40 && (!hasLimit || isIncome || limit > 0) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        CategoryIcon(symbol: symbol, colorHex: colorHex, size: 44)
                        TextField("Category name", text: $name)
                            .font(.title3)
                            .textInputAutocapitalization(.words)
                    }
                    if category == nil {
                        Toggle("Income category", isOn: $isIncome)
                    }
                }

                if !isIncome {
                    Section {
                        Toggle("Monthly limit", isOn: $hasLimit.animation())
                        if hasLimit {
                            CurrencyField(title: "Limit", value: $limit, currencyCode: settings.currencyCode)
                        }
                    } footer: {
                        Text("You'll get an alert at \(Int(settings.budgetWarningThreshold * 100))% and when you go over. Change this in Settings › Notifications.")
                    }
                }

                Section("Color") { ColorPalettePicker(selection: $colorHex) }
                Section("Icon") { SymbolPicker(symbols: DefaultData.categorySymbols, selection: $symbol, colorHex: colorHex) }

                if category != nil {
                    Section {
                        Button("Delete Category", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Its transactions and bills will become uncategorized.")
                    }
                }
            }
            .navigationTitle(category == nil ? "New Category" : "Edit Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
            }
            .onAppear(perform: load)
            .confirmationDialog("Delete \(category?.name ?? "category")?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let category { context.delete(category) }
                    try? context.save()
                    dismiss()
                }
            }
        }
    }

    private func load() {
        guard let category else { return }
        name = category.name
        symbol = category.symbol
        colorHex = category.colorHex
        isIncome = category.isIncome
        hasLimit = (category.monthlyLimit ?? 0) > 0
        limit = category.monthlyLimit ?? 0
    }

    private func save() {
        let target: BudgetCategory
        if let category {
            target = category
        } else {
            target = BudgetCategory(name: trimmedName, symbol: symbol, colorHex: colorHex, isIncome: isIncome,
                                    sortOrder: (allCategories.map(\.sortOrder).max() ?? 0) + 1)
            context.insert(target)
        }
        target.name = trimmedName
        target.symbol = symbol
        target.colorHex = colorHex
        target.monthlyLimit = (hasLimit && !target.isIncome && limit > 0) ? limit : nil
        try? context.save()
        BudgetAlertEngine.evaluate(context: context)
        dismiss()
    }
}
