import SwiftData
import SwiftUI

struct BillEditorView: View {
    let bill: Bill?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(filter: #Predicate<BudgetCategory> { !$0.isIncome }, sort: \BudgetCategory.sortOrder)
    private var categories: [BudgetCategory]
    @Query(sort: \Account.name) private var accounts: [Account]
    @State private var payFromID: UUID?

    @State private var name = ""
    @State private var amount: Decimal = 0
    @State private var dueDate = Date.now
    @State private var frequency: BillFrequency = .monthly
    @State private var categoryID: UUID?
    @State private var isSubscription = false
    @State private var isAutoPay = false
    @State private var remindDaysBefore = 2
    @State private var note = ""
    @State private var confirmDelete = false

    private let reminderOptions = [-1, 0, 1, 2, 3, 7]

    private func reminderLabel(_ days: Int) -> String {
        switch days {
        case -1: "Off"
        case 0: "On the due date"
        case 1: "1 day before"
        case 7: "1 week before"
        default: "\(days) days before"
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedName.isEmpty && trimmedName.count <= 80 && amount > 0 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (e.g. Rent, Netflix)", text: $name)
                        .textInputAutocapitalization(.words)
                    CurrencyField(title: "Amount", value: $amount, currencyCode: settings.currencyCode)
                }
                Section {
                    DatePicker("Next due date", selection: $dueDate, displayedComponents: .date)
                    Picker("Repeats", selection: $frequency) {
                        ForEach(BillFrequency.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Category", selection: $categoryID) {
                        Text("None").tag(UUID?.none)
                        ForEach(categories) { Label($0.name, systemImage: $0.symbol).tag(Optional($0.id)) }
                    }
                }
                Section {
                    Toggle("Subscription", isOn: $isSubscription)
                    Toggle("Paid automatically (autopay)", isOn: $isAutoPay.animation())
                    if isAutoPay {
                        Picker("Take it from", selection: $payFromID) {
                            Text("Don't deduct").tag(UUID?.none)
                            ForEach(accounts) { Text($0.displayName).tag(Optional($0.id)) }
                        }
                    }
                    Picker("Reminder", selection: $remindDaysBefore) {
                        ForEach(reminderOptions, id: \.self) { Text(reminderLabel($0)).tag($0) }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if isAutoPay, let account = accounts.first(where: { $0.id == payFromID }) {
                            Text("On each due date Pebble adds this bill as an expense and takes it off \(account.name)'s balance.")
                        }
                        if !settings.billRemindersEnabled {
                            Text("Bill reminders are turned off in Settings › Notifications.")
                        } else {
                            Text("Reminders arrive at 9:00 AM.")
                        }
                    }
                }
                Section {
                    TextField("Note", text: $note, axis: .vertical).lineLimit(1...4)
                }
                if bill != nil {
                    Section { Button("Delete Bill", role: .destructive) { confirmDelete = true } }
                }
            }
            .navigationTitle(bill == nil ? "New Bill" : "Edit Bill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
            }
            .onAppear(perform: load)
            .confirmationDialog("Delete this bill?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let bill {
                        NotificationManager.shared.cancelReminder(for: bill.id)
                        context.delete(bill)
                        try? context.save()
                    }
                    dismiss()
                }
            }
        }
    }

    private func load() {
        guard let bill else { return }
        name = bill.name
        amount = bill.amount
        dueDate = bill.nextDueDate
        frequency = bill.frequency
        categoryID = bill.category?.id
        isSubscription = bill.isSubscription
        isAutoPay = bill.isAutoPay
        payFromID = bill.payFrom?.id
        remindDaysBefore = bill.remindDaysBefore
        note = bill.note
    }

    private func save() {
        let target: Bill
        if let bill {
            target = bill
        } else {
            target = Bill(name: trimmedName, amount: amount, nextDueDate: dueDate, frequency: frequency)
            context.insert(target)
        }
        target.name = trimmedName
        target.amount = amount
        target.nextDueDate = dueDate
        target.frequency = frequency
        target.category = categories.first { $0.id == categoryID }
        target.isSubscription = isSubscription
        target.isAutoPay = isAutoPay
        target.payFrom = isAutoPay ? accounts.first { $0.id == payFromID } : nil
        target.remindDaysBefore = remindDaysBefore
        target.note = String(note.prefix(500))
        try? context.save()
        Task {
            await NotificationManager.shared.requestAuthorization()
            NotificationManager.shared.scheduleReminder(for: target)
        }
        dismiss()
    }
}
