import SwiftData
import SwiftUI

struct GoalEditorView: View {
    let goal: SavingsGoal?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings

    @State private var name = ""
    @State private var target: Decimal = 0
    @State private var startingAmount: Decimal = 0
    @State private var hasDeadline = false
    @State private var deadline = Calendar.current.date(byAdding: .month, value: 6, to: .now) ?? .now
    @State private var symbol = DefaultData.goalSymbols[0]
    @State private var colorHex = "#118896"

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedName.isEmpty && trimmedName.count <= 60 && target > 0 && startingAmount >= 0 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        CategoryIcon(symbol: symbol, colorHex: colorHex, size: 44)
                        TextField("Goal name (e.g. Emergency fund)", text: $name)
                            .font(.title3)
                            .textInputAutocapitalization(.words)
                    }
                }
                Section {
                    LabeledContent("Target") {
                        CurrencyField(title: "Target", value: $target, currencyCode: settings.currencyCode)
                            .multilineTextAlignment(.trailing)
                    }
                    if goal == nil {
                        LabeledContent("Already saved") {
                            CurrencyField(title: "0", value: $startingAmount, currencyCode: settings.currencyCode)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    Toggle("Target date", isOn: $hasDeadline.animation())
                    if hasDeadline {
                        DatePicker("Reach by", selection: $deadline, in: Date.now..., displayedComponents: .date)
                    }
                } footer: {
                    if hasDeadline, target > 0,
                       let monthly = GoalMath.monthlyNeeded(target: target, saved: goal?.saved ?? startingAmount, deadline: deadline) {
                        Text("Save about \(settings.format(monthly)) a month to get there.")
                    }
                }
                Section("Color") { ColorPalettePicker(selection: $colorHex) }
                Section("Icon") { SymbolPicker(symbols: DefaultData.goalSymbols, selection: $symbol, colorHex: colorHex) }
            }
            .navigationTitle(goal == nil ? "New Goal" : "Edit Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let goal else { return }
        name = goal.name
        target = goal.target
        symbol = goal.symbol
        colorHex = goal.colorHex
        hasDeadline = goal.targetDate != nil
        if let date = goal.targetDate { deadline = date }
    }

    private func save() {
        let model: SavingsGoal
        if let goal {
            model = goal
        } else {
            model = SavingsGoal(name: trimmedName, symbol: symbol, colorHex: colorHex, target: target)
            context.insert(model)
            if startingAmount > 0 {
                let initial = GoalContribution(amount: startingAmount, note: "Starting balance")
                context.insert(initial)
                initial.goal = model
            }
        }
        model.name = trimmedName
        model.target = target
        model.symbol = symbol
        model.colorHex = colorHex
        model.targetDate = hasDeadline ? deadline : nil
        try? context.save()
        dismiss()
    }
}
