import SwiftData
import SwiftUI

/// "Help me save": a few questions about the goal and the user's money, then a personal,
/// step-by-step plan built from their own spending. Starting it creates the goal with the
/// plan attached as a checklist.
struct SavingsCoachView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(InsightsView.recentEntries) private var entries: [LedgerEntry]
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @Query(sort: \Account.name) private var accounts: [Account]
    @Query private var bills: [Bill]
    @Query private var goals: [SavingsGoal]

    private enum Step: Int, CaseIterable { case goal, amount, money, cuts, plan }

    @State private var step = Step.goal
    @State private var kind: SavingsCoach.GoalKind?
    @State private var name = ""
    @State private var target: Decimal = 0
    @State private var saved: Decimal = 0
    @State private var deadline = Calendar.current.date(byAdding: .month, value: 12, to: .now) ?? .now
    @State private var frequency = SavingsCoach.PayFrequency.monthly
    @State private var pace = SavingsCoach.Pace.steady
    /// How the user sees each everyday category: essential, can cut, or not spent on.
    @State private var roles: [UUID: SpendRole] = [:]

    enum SpendRole: String, CaseIterable, Identifiable {
        case essential, cut, none
        var id: String { rawValue }
        var label: String {
            switch self {
            case .essential: "Essential"
            case .cut: "Can cut"
            case .none: "Don't use"
            }
        }
    }

    /// Categories the user said they can cut back on.
    private var chosen: Set<UUID> { Set(roles.filter { $0.value == .cut }.keys) }
    @State private var adjustBudgets = true
    /// Take-home pay per month, filled in from recorded income when there is some.
    @State private var income: Decimal = 0
    @State private var incomeWasFilled = false
    @State private var showOnHome = true
    @State private var prefilled = false
    @State private var outcome: BudgetOutcome?
    /// Goals made after this (i.e. the one this screen just saved) aren't "other" goals.
    @State private var openedAt = Date.now

    /// What happened to the user's budgets when they tapped Start.
    private enum BudgetOutcome: Identifiable {
        case updated(count: Int)
        case skipped(reason: String)
        var id: String {
            switch self {
            case .updated(let count): "updated-\(count)"
            case .skipped(let reason): "skipped-\(reason)"
            }
        }
    }

    /// Categories never offered as cuts: costs that can't easily shrink.
    private static let protectedKeys: Set = ["housing", "utilities", "insurance", "debt"]

    // MARK: Derived

    private var goalName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((trimmed.isEmpty ? kind?.defaultName ?? "Savings" : trimmed).prefix(60))
    }

    private var earliestDate: Date { Calendar.current.date(byAdding: .month, value: 1, to: .now) ?? .now }

    /// The last three full months, one array each.
    private var history: [[Insights.Txn]] {
        let txns = entries.map(Insights.Txn.init)
        let full = MonthRange.trailing(4, from: .now).dropLast().map { range in
            txns.filter { $0.date >= range.start && $0.date < range.end }
        }
        guard full.allSatisfy(\.isEmpty) else { return Array(full) }
        // Nothing in earlier months yet: use this month so far rather than nothing.
        let current = MonthRange.interval(containing: .now)
        return [txns.filter { $0.date >= current.start && $0.date < current.end }]
    }

    /// True when the numbers come from this month only, because there's no earlier history.
    private var usesThisMonthOnly: Bool {
        let txns = entries.map(Insights.Txn.init)
        let start = MonthRange.trailing(4, from: .now).first?.start ?? .distantPast
        let current = MonthRange.interval(containing: .now).start
        return !txns.contains { $0.date >= start && $0.date < current }
    }

    /// True when Pebble had no spending to go on and used typical proportions instead.
    private var usesTypicalSplit: Bool {
        usualByCategory.filter { id, _ in categories.contains { $0.id == id && !$0.isIncome && !Self.protectedKeys.contains($0.key ?? "") } }.isEmpty
    }

    private var usualByCategory: [UUID: Decimal] {
        let active = history.filter { !$0.isEmpty }
        guard !active.isEmpty else { return [:] }
        let counted = active.flatMap { $0 }.filter { $0.kind == .expense && !$0.isExcluded }
        return Insights.totalsByCategory(counted).mapValues { $0 / Decimal(active.count) }
    }

    /// Every everyday category (not rent, bills or loans), biggest usual spend first.
    private var everydayCategories: [BudgetCategory] {
        let usual = usualByCategory
        return categories
            .filter { !$0.isIncome && !Self.protectedKeys.contains($0.key ?? "") }
            .sorted { a, b in
                let (ua, ub) = (usual[a.id] ?? 0, usual[b.id] ?? 0)
                return ua != ub ? ua > ub : a.sortOrder < b.sortOrder
            }
    }

    private var payday: Int? {
        SavingsCoach.usualPayday(entries.filter { $0.kind == .income && !$0.isExcluded }.map(\.date))
    }

    private var answers: SavingsCoach.Answers {
        SavingsCoach.Answers(
            kind: kind ?? .other, name: goalName, target: target, alreadySaved: saved, deadline: deadline,
            frequency: frequency, payday: payday, pace: pace,
            cutCategories: categories.filter { chosen.contains($0.id) }.map { .init(id: $0.id, key: $0.key, name: $0.name) },
            savingsAccount: accounts.first { $0.kind == .savings }?.name,
            subscriptions: bills.filter(\.isSubscription).map { .init(name: $0.name, monthly: $0.monthlyCost) },
            otherGoalsMonthly: otherGoalNeeds.reduce(0) { $0 + $1.monthly },
            monthlyIncome: income > 0 ? income : nil)
    }

    private var plan: SavingsCoach.Plan {
        SavingsCoach.make(answers, history: history, money: { settings.format($0) })
    }

    /// The user's whole month with this goal and every other dated goal: fixed costs,
    /// what each goal needs, and what's left to spend on each everyday category.
    private var wholeBudget: SavingsCoach.WholeBudget {
        let plan = plan
        let usual = usualByCategory
        var fixed = Decimal.zero
        for category in categories where Self.protectedKeys.contains(category.key ?? "") {
            let fromBills = bills.filter { !$0.isSubscription && $0.category?.id == category.id }.reduce(Decimal.zero) { $0 + $1.monthlyCost }
            fixed += max(fromBills, usual[category.id] ?? 0)
        }
        let needs = [SavingsCoach.GoalNeed(name: goalName, monthly: plan.monthly, isNew: true)] + otherGoalNeeds
        // Only the categories the user said they spend on (essential or can cut).
        let spentOn = everydayCategories.filter { (roles[$0.id] ?? .none) != .none }
        let room = plan.basis.usualIncome - SavingsPlanner.roundUp(fixed) - needs.reduce(0) { $0 + $1.monthly }
        var everyday: [UUID: Decimal] = [:]
        let typicalWeight: (BudgetCategory) -> Decimal = { SavingsCoach.typicalShares[$0.key ?? ""] ?? 4 }
        if spentOn.allSatisfy({ (usual[$0.id] ?? 0) == 0 }) {
            // No spending recorded for them yet: share what's left using typical proportions.
            everyday = SavingsCoach.split(room, weights: Dictionary(uniqueKeysWithValues: spentOn.map { ($0.id, typicalWeight($0)) }))
        } else {
            let typicalTotal = spentOn.reduce(Decimal.zero) { $0 + typicalWeight($1) }
            for category in spentOn {
                if let amount = usual[category.id], amount > 0 {
                    everyday[category.id] = amount
                } else if room > 0, typicalTotal > 0 {
                    // Said they spend on it but nothing recorded yet: a typical share as a starting point.
                    everyday[category.id] = SavingsPlanner.cents(room * typicalWeight(category) / typicalTotal / 2)
                }
            }
        }
        let targets = Dictionary(uniqueKeysWithValues: plan.basis.cuts.map { ($0.categoryID, SavingsPlanner.budget(for: $0)) })
        let essentials = Set(roles.filter { $0.value == .essential }.keys)
        let days = Calendar.current.range(of: .day, in: .month, for: .now)?.count ?? 30
        return SavingsCoach.wholeBudget(income: plan.basis.usualIncome, fixed: SavingsPlanner.roundUp(fixed), goals: needs,
                                        everyday: everyday, targets: targets, essentials: essentials, daysInMonth: days)
    }

    /// What each of the user's other unfinished, dated goals needs per month.
    private var otherGoalNeeds: [SavingsCoach.GoalNeed] {
        goals.sorted { $0.createdAt < $1.createdAt }.filter { !$0.isComplete && $0.createdAt < openedAt }.compactMap { goal in
            guard let monthly = GoalMath.monthlyNeeded(target: goal.target, saved: goal.saved, deadline: goal.targetDate),
                  monthly > 0 else { return nil }
            return .init(name: goal.name, monthly: SavingsPlanner.roundUp(monthly))
        }
    }

    /// Fixed-cost limits to set alongside the everyday ones.
    private var fixedLimits: [(BudgetCategory, Decimal)] {
        let usual = usualByCategory
        return categories.filter { Self.protectedKeys.contains($0.key ?? "") }.compactMap { category in
            let fromBills = bills.filter { !$0.isSubscription && $0.category?.id == category.id }.reduce(Decimal.zero) { $0 + $1.monthlyCost }
            let amount = SavingsPlanner.roundUp(max(fromBills, usual[category.id] ?? 0))
            return amount > 0 ? (category, amount) : nil
        }
    }

    private var canContinue: Bool {
        switch step {
        case .goal: kind != nil
        case .amount: target > 0 && target > saved && target < 100_000_000
        default: true
        }
    }

    // MARK: View

    var body: some View {
        NavigationStack {
            Form {
                switch step {
                case .goal: goalStep
                case .amount: amountStep
                case .money: moneyStep
                case .cuts: cutsStep
                case .plan: planStep
                }
            }
            .themedListBackground()
            .navigationTitle(step == .plan ? "Your plan" : "Step \(step.rawValue + 1) of 4")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step == .goal {
                        Button("Cancel") { dismiss() }
                    } else {
                        Button("Back") { move(-1) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if step == .plan {
                        Button("Start", action: start).bold()
                    } else {
                        Button("Next") { move(1) }.bold().disabled(!canContinue)
                    }
                }
            }
            .onAppear(perform: prefill)
            .alert(item: $outcome) { outcome in
                switch outcome {
                case .updated(let count):
                    return Alert(title: Text("Plan started"),
                                 message: Text("\(count) monthly budget\(count == 1 ? " was" : "s were") updated. See them in Plan › Budgets."),
                                 dismissButton: .default(Text("OK")) { dismiss() })
                case .skipped(let reason):
                    return Alert(title: Text("Budgets not changed"), message: Text(reason),
                                 primaryButton: .default(Text("Go back")),
                                 secondaryButton: .default(Text("Start anyway")) { saveGoal(); dismiss() })
                }
            }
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

    // MARK: Questions

    @ViewBuilder private var goalStep: some View {
        question("What are you saving for?", "Pick the closest one. Your plan is built around it.")
        Section {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(SavingsCoach.GoalKind.allCases) { option in
                    let selected = kind == option
                    Button {
                        kind = option
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: option.symbol).font(.title2)
                            Text(option.label).font(.subheadline.weight(.medium))
                        }
                        .frame(maxWidth: .infinity, minHeight: 84)
                        .foregroundStyle(selected ? Color.white : Theme.accent)
                        .background(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.accentSoft),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        if let kind {
            Section {
                TextField(kind.defaultName, text: $name).textInputAutocapitalization(.sentences)
            } header: {
                Text("Give it a name")
            } footer: {
                Text("For example \"Japan in spring\" or \"New laptop\".")
            }
        }
    }

    @ViewBuilder private var amountStep: some View {
        question("How much, and by when?", "Be realistic: a goal you can reach beats one you give up on.")
        Section {
            CurrencyField(title: "Amount", value: $target, currencyCode: settings.currencyCode).font(.title3)
            DatePicker("By", selection: $deadline, in: earliestDate..., displayedComponents: .date)
        } footer: {
            if kind == .emergency {
                let suggestion = SavingsCoach.emergencyTarget(usualSpending: plan.basis.usualSpending)
                if suggestion > 0 {
                    Button("Use 3 months of your spending: \(settings.format(suggestion))") { target = suggestion }
                        .font(.footnote.weight(.medium))
                }
            }
        }
        Section {
            CurrencyField(title: "0", value: $saved, currencyCode: settings.currencyCode)
        } header: {
            Text("Already saved towards it")
        } footer: {
            Text("Leave 0 if you're starting from scratch.")
        }
    }

    @ViewBuilder private var moneyStep: some View {
        question("How do you get paid?", "Pebble times your transfers for payday, so you save before you spend.")
        Section {
            Picker("Paid", selection: $frequency) {
                ForEach(SavingsCoach.PayFrequency.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        Section {
            CurrencyField(title: "0", value: $income, currencyCode: settings.currencyCode)
        } header: {
            Text("Take-home pay each month")
        } footer: {
            Text(incomeWasFilled ? "From the income you've added in Pebble. Change it if it's not right."
                                 : "What lands in your account after tax. Pebble uses it to check your plan fits and to set your budget.")
        }
        let basis = plan.basis
        if basis.hasHistory {
            Section {
                LabeledContent("You usually spend", value: settings.format(SavingsPlanner.roundUp(basis.usualSpending)))
                if frequency == .monthly, let payday {
                    LabeledContent("Pay usually arrives", value: "around the \(SavingsCoach.ordinal(payday))")
                }
            } header: {
                Text(usesThisMonthOnly ? "From this month so far" : "From your last 3 months")
            } footer: {
                Text("Pebble uses this to check your plan fits.")
            }
        }
    }

    @ViewBuilder private var cutsStep: some View {
        question("What do you spend on each month?",
                 "Mark each one. Pebble keeps your essentials, trims what you can cut, and gives no budget to anything you don't spend on. Rent, bills and loans are handled separately.")
        Section {
            ForEach(everydayCategories) { category in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        CategoryIcon(category: category, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.name)
                            if let usual = usualByCategory[category.id] {
                                Text("Usually \(settings.format(SavingsPlanner.roundUp(usual))) a month")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Picker(category.name, selection: Binding(get: { roles[category.id] ?? .none },
                                                             set: { roles[category.id] = $0 })) {
                        ForEach(SpendRole.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .padding(.vertical, 4)
            }
        } footer: {
            Text("\(roles.values.filter { $0 == .essential }.count) essential · \(chosen.count) to cut back on · \(roles.values.filter { $0 == .none }.count) not used")
        }
        Section {
            Picker("Pace", selection: $pace) {
                ForEach(SavingsCoach.Pace.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } header: {
            Text("How hard should Pebble cut what you can cut?")
        } footer: {
            Text(pace.detail)
        }
    }

    // MARK: Plan

    @ViewBuilder private var planStep: some View {
        let plan = plan
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: (kind ?? .other).symbol)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 36, height: 36)
                        .background(Theme.accentSoft, in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(goalName).font(.headline)
                        Text("\(settings.format(target)) by \(deadline.formatted(.dateTime.month(.wide).year()))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Text(frequency == .monthly ? "Save \(settings.format(plan.perPayday)) a month"
                                           : "Save \(settings.format(plan.perPayday)) \(frequency == .weekly ? "a week" : "every 2 weeks")")
                    .font(.title2.bold())
                status(plan.basis)
            }
            .padding(.vertical, 4)
        }

        Section {
            ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, item in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(item.id == "gap" ? Theme.warning : Theme.accent, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.body.weight(.semibold))
                        Text(item.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Your plan, step by step")
        } footer: {
            Text("You'll get these as a checklist on the goal, so you can tick them off.")
        }

        if !plan.milestones.isEmpty {
            Section("Milestones") {
                ForEach(plan.milestones) { milestone in
                    LabeledContent(milestone.date.formatted(.dateTime.month(.wide).year()),
                                   value: settings.format(milestone.amount))
                }
            }
        }

        monthlyBudgetSections

        Section {
            Toggle("Show on Home", isOn: $showOnHome)
        }
    }

    // MARK: Whole budget

    @ViewBuilder private var monthlyBudgetSections: some View {
        let budget = wholeBudget
        Section {
            Toggle("Adjust my budgets for me", isOn: $adjustBudgets.animation())
        } header: {
            Text("Your monthly budget")
        } footer: {
            Text("Pebble fits this goal, your other goals and your bills into what you earn, then sets a limit for everything else.")
        }

        if adjustBudgets {
            if income <= 0 {
                Section {
                    Text("Add your take-home pay so Pebble can work out your month.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Add take-home pay") { withAnimation { step = .money } }
                }
            } else {
                Section {
                    LabeledContent("You usually earn", value: settings.format(SavingsPlanner.roundDown(budget.income)))
                    LabeledContent("Rent, bills and loans", value: "−\(settings.format(budget.fixed))")
                    ForEach(budget.goals) { goal in
                        LabeledContent(goal.isNew ? "\(goal.name) (this plan)" : goal.name,
                                       value: "−\(settings.format(goal.monthly))")
                    }
                    LabeledContent {
                        Text(settings.format(max(budget.spendable, 0))).bold()
                    } label: {
                        Text("Left for everyday spending").bold()
                    }
                } header: {
                    Text("How your month adds up")
                } footer: {
                    if budget.goals.count > 1 {
                        Text("Includes every goal with a target date.")
                    }
                }

                if budget.shortBy > 0 {
                    Section {
                        Label("Your goals and bills come to \(settings.format(budget.shortBy)) more than you earn, so there's nothing left to budget.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.warning)
                        Button("Change the date") { withAnimation { step = .amount } }
                    }
                } else if budget.lines.isEmpty {
                    Section {
                        Text("Add your bills or a few expenses so Pebble can suggest a limit for each category.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    if budget.essentialsDontFit {
                        Section {
                            Label("This is very tight: your essentials usually cost \(settings.format(SavingsPlanner.roundUp(budget.essentialsUsual))), but only \(settings.format(budget.spendable)) is left after saving.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline)
                                .foregroundStyle(Theme.warning)
                            Button("Try a later date") { withAnimation { step = .amount } }
                        }
                    }
                    Section {
                        VStack(spacing: 2) {
                            Text("You can spend about").font(.subheadline).foregroundStyle(.secondary)
                            Text(settings.format(budget.daily)).font(.system(size: 36, weight: .bold, design: .rounded))
                            Text("a day on everyday things").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)

                        ForEach(budget.lines) { line in
                            if let category = categories.first(where: { $0.id == line.categoryID }) {
                                HStack(spacing: 12) {
                                    CategoryIcon(category: category, size: 32)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(category.name)
                                        Text(usesTypicalSplit ? "\(settings.format(budget.perDay(line.cap))) a day"
                                             : "\(settings.format(budget.perDay(line.cap))) a day · usually \(settings.format(SavingsPlanner.roundUp(line.usual)))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(settings.format(line.cap)).monospacedDigit()
                                }
                            }
                        }
                        if budget.spare > 0 {
                            LabeledContent("Spare each month", value: settings.format(budget.spare))
                        }
                    } header: {
                        Text("What you can spend each month")
                    } footer: {
                        Text(budget.isTight
                             ? "To fit all your goals, what you said you can cut is trimmed first and your essentials last. If this feels too tight, try a later date. Tap Start to set these as your budgets."
                             : usesTypicalSplit
                                ? "Pebble doesn't have your spending yet, so this uses typical proportions. Tap Start to set these as your budgets, and adjust them any time."
                                : "Tap Start to set these as your monthly budgets, including rent and bills. You can change any of them later.")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func status(_ basis: SavingsPlanner.Plan) -> some View {
        if !basis.hasHistory {
            Label("Add a month of spending so Pebble can check this fits.", systemImage: "info.circle")
                .font(.subheadline).foregroundStyle(.secondary)
        } else if basis.shortBy > 0 {
            Label("A stretch: you'd be about \(settings.format(basis.shortBy)) short each month. See step \(gapStepNumber).",
                  systemImage: "exclamationmark.circle")
                .font(.subheadline).foregroundStyle(Theme.warning)
        } else if basis.cuts.isEmpty {
            Label("This fits what you usually have left each month.", systemImage: "checkmark.circle.fill")
                .font(.subheadline).foregroundStyle(Theme.positive)
        } else {
            Label("This works with the small changes below.", systemImage: "checkmark.circle.fill")
                .font(.subheadline).foregroundStyle(Theme.positive)
        }
    }

    private var gapStepNumber: Int { (plan.steps.firstIndex { $0.id == "gap" } ?? 0) + 1 }

    // MARK: Actions

    private func move(_ offset: Int) {
        guard let next = Step(rawValue: step.rawValue + offset) else { return }
        withAnimation { step = next }
    }

    /// Picks the categories the user spends most on that are easiest to trim.
    private func prefill() {
        guard !prefilled else { return }
        prefilled = true
        let recorded = settings.monthlyIncome ?? SavingsPlanner.roundDown(plan.basis.usualIncome)
        if recorded > 0 {
            income = recorded
            incomeWasFilled = true
        }
        // A sensible first guess the user can change: essentials are essential, used extras can be cut,
        // and anything never used is marked "Don't use".
        let usual = usualByCategory
        let defaultUsed: Set = ["groceries", "transport", "health", "dining", "shopping", "entertainment", "personal", "subscriptions"]
        for category in everydayCategories {
            let key = category.key ?? ""
            let used = usual.isEmpty ? defaultUsed.contains(key) : (usual[category.id] ?? 0) > 0
            roles[category.id] = !used ? .none : SavingsCoach.essentialKeys.contains(key) ? .essential : .cut
        }
    }

    private func start() {
        // Explain, rather than silently skip, when the budgets can't be set.
        if adjustBudgets {
            let budget = wholeBudget
            if income <= 0 {
                outcome = .skipped(reason: "Add your take-home pay on step 3 so Pebble can work out your budgets. You can also start the plan without changing them.")
                return
            }
            if budget.shortBy > 0 {
                outcome = .skipped(reason: "Your goals and bills come to more than your take-home pay, so there's nothing left to budget. Try a later date, or start the plan without changing your budgets.")
                return
            }
            if budget.lines.isEmpty && fixedLimits.isEmpty {
                outcome = .skipped(reason: "Pebble needs your bills or a few expenses to set budgets. You can start the plan now and set budgets later.")
                return
            }
        }
        let count = saveGoal()
        if adjustBudgets {
            outcome = .updated(count: count)
        } else {
            dismiss()
        }
    }

    /// Saves the goal and its plan and, if asked, the budgets. Returns how many budgets changed.
    @discardableResult
    private func saveGoal() -> Int {
        var changed = 0
        let plan = plan
        let goal = SavingsGoal(name: goalName, symbol: (kind ?? .other).symbol, colorHex: settings.accentTheme.hex,
                               target: target, targetDate: deadline)
        goal.plan = StoredSavingsPlan(monthly: plan.monthly, perPayday: plan.perPayday, frequency: frequency,
                                      startSaved: saved, start: .now, steps: plan.steps)
        context.insert(goal)
        if saved > 0 {
            let initial = GoalContribution(amount: saved, note: "Already saved")
            context.insert(initial)
            initial.goal = goal
        }
        if adjustBudgets, income > 0 {
            let budget = wholeBudget
            if budget.shortBy == 0 {
                let capped = Set(budget.lines.map(\.categoryID))
                for line in budget.lines {
                    if let category = categories.first(where: { $0.id == line.categoryID }) {
                        category.monthlyLimit = line.cap
                        changed += 1
                    }
                }
                // Everyday categories with no room left lose their old limit, so the totals add up.
                for category in categories where !category.isIncome && !capped.contains(category.id)
                    && !Self.protectedKeys.contains(category.key ?? "") && (category.monthlyLimit ?? 0) > 0 {
                    category.monthlyLimit = nil
                }
                for (category, amount) in fixedLimits {
                    category.monthlyLimit = amount
                    changed += 1
                }
            }
        }
        if income > 0 { settings.monthlyIncome = income }
        try? context.save()
        if showOnHome { settings.homePlanGoalID = goal.id }
        return changed
    }
}
