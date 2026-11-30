import SwiftData
import SwiftUI

/// "Help me save $X for Y by a date": works out the monthly amount, checks it against the
/// user's usual month, and suggests where to spend less if it doesn't fit.
struct SavingsPlanView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(InsightsView.recentEntries) private var entries: [LedgerEntry]
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]

    @State private var name = ""
    @State private var amount: Decimal = 0
    @State private var deadline = Calendar.current.date(byAdding: .month, value: 6, to: .now) ?? .now
    @State private var applyBudgets = true
    @State private var showOnHome = true
    /// Set when opened from the "What are you saving for?" page, to go back to it.
    var onBack: (() -> Void)? = nil

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedName.isEmpty && trimmedName.count <= 60 && amount > 0 }
    private var earliestDate: Date { Calendar.current.date(byAdding: .month, value: 1, to: .now) ?? .now }

    private var plan: SavingsPlanner.Plan? {
        guard amount > 0 else { return nil }
        let calendar = Calendar.current
        // The last three full months.
        let months = MonthRange.trailing(4, from: .now, calendar: calendar).dropLast()
        let txns = entries.map(Insights.Txn.init)
        let history = months.map { range in txns.filter { $0.date >= range.start && $0.date < range.end } }
        let flexible = Set(categories.filter { $0.key.map(SavingsPlanner.flexibleCategoryKeys.contains) ?? false }.map(\.id))
        return SavingsPlanner.make(target: amount, deadline: deadline, history: Array(history), flexibleCategories: flexible)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What are you saving for?", text: $name)
                        .textInputAutocapitalization(.sentences)
                    CurrencyField(title: "Amount", value: $amount, currencyCode: settings.currencyCode)
                    DatePicker("By", selection: $deadline, in: earliestDate..., displayedComponents: .date)
                } footer: {
                    Text("For example a holiday, a new phone or an emergency fund.")
                }

                if let plan { planSections(plan) }
            }
            .navigationTitle("Savings plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if let onBack { Button("Back", action: onBack) } else { Button("Cancel") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
            }
        }
    }

    @ViewBuilder
    private func planSections(_ plan: SavingsPlanner.Plan) -> some View {
        Section("Your plan") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Save \(settings.format(plan.monthly)) a month").font(.title3.bold())
                Text("About \(settings.format(plan.weekly)) a week for \(plan.months) month\(plan.months == 1 ? "" : "s")")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            status(plan)
        }

        if !plan.cuts.isEmpty {
            Section {
                ForEach(plan.cuts) { cut in
                    if let category = categories.first(where: { $0.id == cut.categoryID }) {
                        HStack(spacing: 12) {
                            CategoryIcon(category: category)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(category.name)
                                Text("Usually \(settings.format(SavingsPlanner.roundUp(cut.usual)))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("−\(settings.format(cut.cut))").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                        }
                    }
                }
                Toggle("Set these as monthly budgets", isOn: $applyBudgets)
            } header: {
                Text("Spend a little less on")
            } footer: {
                Text("Based on your last 3 months. Only everyday extras are suggested, and none by more than 30%. Budgets you've already set lower are kept.")
            }
        }

        if plan.shortBy > 0 {
            Section {
                Text("Even with these changes you'd be about \(settings.format(plan.shortBy)) short each month.")
                    .font(.subheadline)
                if let date = plan.suggestedDate {
                    Button("Move the date to \(date.formatted(.dateTime.month(.wide).year()))") {
                        withAnimation { deadline = date }
                    }
                }
            }
        }

        Section {
            Toggle("Show on Home", isOn: $showOnHome)
        } footer: {
            Text("Keeps your progress and this month's target on the Home screen. You can turn this off any time from the goal.")
        }
    }

    @ViewBuilder
    private func status(_ plan: SavingsPlanner.Plan) -> some View {
        if !plan.hasHistory {
            Label("Add a month of income and spending so Pebble can check this fits.", systemImage: "info.circle")
                .font(.subheadline).foregroundStyle(.secondary)
        } else if !plan.hasIncome {
            Label("Pebble can't see your income yet, so it suggests spending less to cover the whole amount.", systemImage: "info.circle")
                .font(.subheadline).foregroundStyle(.secondary)
        } else if plan.free >= plan.monthly {
            Label("This fits. You usually have about \(settings.format(SavingsPlanner.roundDown(plan.free))) left each month.",
                  systemImage: "checkmark.circle.fill")
                .font(.subheadline).foregroundStyle(Theme.positive)
        } else if plan.free > 0 {
            Label("You usually have about \(settings.format(SavingsPlanner.roundDown(plan.free))) left each month, so you'll need to spend a little less.",
                  systemImage: "exclamationmark.circle")
                .font(.subheadline).foregroundStyle(Theme.warning)
        } else {
            Label("You usually spend about as much as you earn, so you'll need to spend a little less.",
                  systemImage: "exclamationmark.circle")
                .font(.subheadline).foregroundStyle(Theme.warning)
        }
    }

    private func save() {
        let goal = SavingsGoal(name: String(trimmedName.prefix(60)), symbol: "target", colorHex: settings.accentTheme.hex,
                               target: amount, targetDate: deadline)
        context.insert(goal)
        if applyBudgets, let plan {
            for cut in plan.cuts {
                guard let category = categories.first(where: { $0.id == cut.categoryID }) else { continue }
                let budget = SavingsPlanner.budget(for: cut)
                if let existing = category.monthlyLimit, existing <= budget { continue }
                category.monthlyLimit = budget
            }
        }
        try? context.save()
        if showOnHome { settings.homePlanGoalID = goal.id }
        dismiss()
    }
}

/// Home card for the savings plan the user chose to show there.
struct SavingsPlanCard: View {
    let goal: SavingsGoal
    @Environment(AppSettings.self) private var settings
    @State private var showDeposit = false

    /// Saved this calendar month (deposits minus withdrawals).
    private var savedThisMonth: Decimal {
        let month = MonthRange.interval(containing: .now)
        return goal.contributions.filter { $0.date >= month.start && $0.date < month.end }.reduce(0) { $0 + $1.amount }
    }

    /// This month's share, worked out from where the goal stood when the month began,
    /// so it doesn't shrink as you add money.
    private var monthlyTarget: Decimal? {
        let start = MonthRange.interval(containing: .now).start
        return GoalMath.monthlyNeeded(target: goal.target, saved: goal.saved - savedThisMonth, deadline: goal.targetDate, now: start)
            .map(SavingsPlanner.roundUp)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Savings plan")
            NavigationLink { GoalDetailView(goal: goal) } label: {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        ZStack {
                            ProgressRing(progress: goal.progress, color: Color(hex: goal.colorHex), lineWidth: 6)
                            Image(systemName: goal.isComplete ? "checkmark" : goal.symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color(hex: goal.colorHex))
                        }
                        .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(goal.name).font(.headline)
                            Text("\(settings.format(goal.saved)) of \(settings.format(goal.target))")
                                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        if let date = goal.targetDate {
                            Text(date.formatted(.dateTime.month(.abbreviated).year()))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if goal.isComplete {
                        Label("Goal reached. Nice work!", systemImage: "party.popper")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Theme.positive)
                    } else if let target = monthlyTarget, target > 0 {
                        let progress = (max(savedThisMonth, 0) / target).doubleValue
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("This month").font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(settings.format(max(savedThisMonth, 0))) of \(settings.format(target))")
                                    .font(.subheadline.weight(.medium)).monospacedDigit()
                            }
                            ProgressBar(value: progress, tint: progress >= 1 ? Theme.positive : Theme.accent)
                        }
                    }

                    if !goal.isComplete {
                        Button { showDeposit = true } label: {
                            Label("Add money", systemImage: "plus").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                }
                .card(padding: 16)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Remove from Home", systemImage: "eye.slash") { settings.homePlanGoalID = nil }
            }
        }
        .sheet(isPresented: $showDeposit) { ContributionSheet(goal: goal, mode: .deposit) }
    }
}
