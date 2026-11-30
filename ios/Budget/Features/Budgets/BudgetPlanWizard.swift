import SwiftData
import SwiftUI

/// "Build my budget": a few questions, then monthly limits for every category and
/// how much that means per day. Answers are pre-filled from recent spending where possible.
struct BudgetPlanWizard: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @Query private var bills: [Bill]
    @Query private var recentEntries: [LedgerEntry]

    private enum Step: Int, CaseIterable { case income, fixed, savings, everyday, result }

    @State private var step = Step.income
    @State private var income: Decimal = 0
    @State private var fixed: [String: Decimal] = [:]
    @State private var savingsRate: Decimal? = 0.2
    @State private var customSavings: Decimal = 0
    @State private var chosen: Set<String> = []
    @State private var history: [String: Decimal] = [:]
    @State private var incomeWasFilled = false
    @State private var prefilled = false
    @State private var applied = false

    /// Set when opened from the "What are you saving for?" page, to go back to it.
    private let onBack: (() -> Void)?

    init(onBack: (() -> Void)? = nil) {
        self.onBack = onBack
        // The last three full months, to pre-fill answers.
        let months = MonthRange.trailing(4, from: .now)
        let start = months.first?.start ?? .distantPast
        let end = MonthRange.interval(containing: .now).start
        _recentEntries = Query(filter: #Predicate<LedgerEntry> { $0.date >= start && $0.date < end && !$0.isExcluded })
    }

    // MARK: Derived

    private static func key(_ category: BudgetCategory) -> String { category.key ?? category.id.uuidString }

    private var fixedCategories: [BudgetCategory] {
        BudgetPlanner.fixedKeys.compactMap { key in categories.first { $0.key == key } }
    }

    private var everydayCategories: [BudgetCategory] {
        categories.filter { !$0.isIncome && !BudgetPlanner.fixedKeys.contains(Self.key($0)) }
    }

    private var savings: Decimal {
        guard let rate = savingsRate else { return max(customSavings, 0) }
        return SavingsPlanner.roundDown(income * rate)
    }

    private var daysInMonth: Int { Calendar.current.range(of: .day, in: .month, for: .now)?.count ?? 30 }

    private var plan: BudgetPlanner.Plan {
        BudgetPlanner.make(.init(
            income: income, fixed: fixed, savings: savings,
            everyday: everydayCategories.map(Self.key).filter(chosen.contains),
            history: history, daysInMonth: daysInMonth))
    }

    private var canContinue: Bool {
        switch step {
        case .income: income > 0
        case .everyday: !chosen.isEmpty
        default: true
        }
    }

    // MARK: View

    var body: some View {
        NavigationStack {
            Form {
                switch step {
                case .income: incomeStep
                case .fixed: fixedStep
                case .savings: savingsStep
                case .everyday: everydayStep
                case .result: resultStep
                }
            }
            .themedListBackground()
            .navigationTitle(step == .result ? "Your budget" : "Step \(step.rawValue + 1) of 4")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step == .income, let onBack {
                        Button("Back", action: onBack)
                    } else if step == .income {
                        Button("Cancel") { dismiss() }
                    } else {
                        Button("Back") { move(-1) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if step == .result {
                        Button("Use this", action: apply).bold().disabled(plan.caps.isEmpty)
                    } else {
                        Button("Next") { move(1) }.bold().disabled(!canContinue)
                    }
                }
            }
            .onAppear(perform: prefill)
            .sensoryFeedback(.success, trigger: applied)
        }
    }

    private func question(_ title: String, _ detail: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title2.bold())
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowBackground(Color.clear)
        }
    }

    // MARK: Steps

    @ViewBuilder private var incomeStep: some View {
        question("How much do you take home each month?", "What lands in your account after tax, from all jobs and side income.")
        Section {
            CurrencyField(title: "Monthly income", value: $income, currencyCode: settings.currencyCode)
                .font(.title3)
        } footer: {
            if incomeWasFilled { Text("Filled in from your income over the last few months. Change it if it's not right.") }
        }
    }

    @ViewBuilder private var fixedStep: some View {
        question("What are your fixed costs?", "The bills that are about the same every month. Leave 0 for anything you don't pay.")
        Section {
            ForEach(fixedCategories) { category in
                let key = Self.key(category)
                HStack(spacing: 12) {
                    CategoryIcon(category: category, size: 32)
                    Text(category.name)
                    Spacer()
                    CurrencyField(title: "0", value: Binding(get: { fixed[key] ?? 0 }, set: { fixed[key] = $0 }),
                                  currencyCode: settings.currencyCode)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                }
            }
        } footer: {
            Text("Filled in from your bills and recent spending where Pebble could.")
        }
    }

    @ViewBuilder private var savingsStep: some View {
        question("How much do you want to save?", "Many people aim for about 20% of what they earn. Pick what feels doable.")
        Section {
            Picker("Save", selection: $savingsRate) {
                ForEach(BudgetPlanner.savingsRates, id: \.self) { rate in
                    Text(rate.formatted(.percent)).tag(Decimal?.some(rate))
                }
                Text("Other").tag(Decimal?.none)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        Section {
            if savingsRate == nil {
                CurrencyField(title: "Amount a month", value: $customSavings, currencyCode: settings.currencyCode)
            }
            LabeledContent("Saving each month", value: settings.format(savings))
            LabeledContent("Left for everyday spending") {
                Text(settings.format(plan.spendable))
                    .foregroundStyle(plan.spendable > 0 ? Color.secondary : Theme.negative)
            }
        } footer: {
            if plan.spendable <= 0 {
                Text("That doesn't leave anything to live on. Try saving a little less.")
            }
        }
    }

    @ViewBuilder private var everydayStep: some View {
        question("What do you spend on?", "Pick everything you spend on in a usual month. Pebble shares what's left between them.")
        Section {
            ForEach(everydayCategories) { category in
                let key = Self.key(category)
                Button {
                    if chosen.contains(key) { chosen.remove(key) } else { chosen.insert(key) }
                } label: {
                    HStack(spacing: 12) {
                        CategoryIcon(category: category, size: 32)
                        Text(category.name).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: chosen.contains(key) ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(chosen.contains(key) ? Theme.accent : Color.secondary)
                    }
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .accessibilityAddTraits(chosen.contains(key) ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var resultStep: some View {
        let plan = plan
        if plan.shortBy > 0 || plan.caps.isEmpty {
            Section {
                Label("Your fixed costs and savings come to \(settings.format(plan.shortBy)) more than you take home.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                Button("Save a little less") { withAnimation { step = .savings } }
            }
        } else {
            Section {
                VStack(spacing: 4) {
                    Text("You can spend about").font(.subheadline).foregroundStyle(.secondary)
                    Text(settings.format(plan.daily)).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("a day on everyday things").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section {
                ForEach(plan.caps) { cap in
                    if let category = everydayCategories.first(where: { Self.key($0) == cap.key }) {
                        HStack(spacing: 12) {
                            CategoryIcon(category: category, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(category.name)
                                Text("\(settings.format(plan.daily(for: cap))) a day")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(settings.format(cap.monthly)).monospacedDigit()
                        }
                    }
                }
            } header: {
                Text("Everyday spending, per month")
            }
        }

        Section {
            LabeledContent("Take-home pay", value: settings.format(income))
            LabeledContent("Fixed costs", value: settings.format(plan.fixedTotal))
            LabeledContent("Savings", value: settings.format(plan.savings))
            LabeledContent("Everyday spending", value: settings.format(plan.everydayTotal))
        } header: {
            Text("How it adds up")
        } footer: {
            Text("Tap **Use this** to set these as your monthly budgets, including your fixed costs. It replaces the budgets you have now, and you can change any of them later.")
        }
    }

    // MARK: Actions

    private func move(_ offset: Int) {
        guard let next = Step(rawValue: step.rawValue + offset) else { return }
        withAnimation { step = next }
    }

    /// Fills in answers from recent months: income, fixed costs and which categories get used.
    private func prefill() {
        guard !prefilled else { return }
        prefilled = true
        let monthsWithData = max(Set(recentEntries.map { Calendar.current.component(.month, from: $0.date) }).count, 1)

        let incomeTotal = recentEntries.filter { $0.kind == .income }.reduce(Decimal.zero) { $0 + $1.amount }
        if incomeTotal > 0 {
            income = SavingsPlanner.roundDown(incomeTotal / Decimal(monthsWithData))
            incomeWasFilled = true
        }

        let expenses = recentEntries.filter { $0.kind == .expense }
        history = BudgetPlanner.averages(expenses.map { ($0.category.map(Self.key), $0.amount) }, months: monthsWithData)

        for key in BudgetPlanner.fixedKeys {
            let fromBills = bills.filter { bill in
                key == "subscriptions" ? bill.isSubscription : (!bill.isSubscription && bill.category?.key == key)
            }.reduce(Decimal.zero) { $0 + $1.monthlyCost }
            // Whichever is higher, so the cap covers what really goes out.
            let amount = max(fromBills, history[key] ?? 0)
            if amount > 0 { fixed[key] = SavingsPlanner.roundUp(amount) }
        }

        let used = everydayCategories.map(Self.key).filter { (history[$0] ?? 0) > 0 }
        chosen = Set(used).union(BudgetPlanner.commonKeys.filter { key in everydayCategories.contains { Self.key($0) == key } })
    }

    private func apply() {
        let plan = plan
        guard !plan.caps.isEmpty else { return }
        let caps = Dictionary(uniqueKeysWithValues: plan.caps.map { ($0.key, $0.monthly) })
        for category in categories where !category.isIncome {
            let key = Self.key(category)
            if let cap = caps[key] {
                category.monthlyLimit = cap
            } else if let amount = fixed[key], amount > 0 {
                category.monthlyLimit = SavingsPlanner.roundUp(amount)
            } else {
                category.monthlyLimit = nil
            }
        }
        try? context.save()
        applied.toggle()
        dismiss()
    }
}
