import Charts
import SwiftData
import SwiftUI

struct GoalsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PlusStore.self) private var plus
    @Query(sort: \SavingsGoal.createdAt) private var allGoals: [SavingsGoal]
    @State private var showAdd = false
    @State private var showPlanner = false
    @State private var paywall: PlusFeature?

    private func openCoach() {
        if plus.isPlus { showPlanner = true } else { paywall = .savingsCoach }
    }

    private func addGoal() {
        if PlusRules.canAddGoal(existing: allGoals.count, isPlus: plus.isPlus) { showAdd = true } else { paywall = .goals }
    }

    private var goals: [SavingsGoal] { allGoals }
    private var totalSaved: Decimal { goals.reduce(0) { $0 + $1.saved } }
    private var totalTarget: Decimal { goals.reduce(0) { $0 + $1.target } }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if goals.isEmpty {
                    ContentUnavailableView {
                        Label("Start saving", systemImage: "target")
                    } description: {
                        Text("Create a goal like an emergency fund or a trip and track your progress.")
                    } actions: {
                        VStack(spacing: 10) {
                            Button("Help Me Save") { openCoach() }.buttonStyle(.borderedProminent)
                            Button("Just Create a Goal") { addGoal() }
                        }
                    }
                    .padding(.top, 60)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Total saved").font(.subheadline).foregroundStyle(.secondary)
                        MoneyText(amount: totalSaved).font(.system(size: 34, weight: .bold, design: .rounded))
                        ProgressBar(value: GoalMath.progress(saved: totalSaved, target: totalTarget), height: 10)
                        Text("of \(settings.format(totalTarget)) across \(goals.count) goal\(goals.count == 1 ? "" : "s")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .heroPanel(Theme.accent)
                    ForEach(goals) { goal in
                        NavigationLink { GoalDetailView(goal: goal) } label: { GoalCard(goal: goal) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { openCoach() } label: { Image(systemName: "wand.and.stars") }
                    .accessibilityLabel("Help me save")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { addGoal() } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add goal")
            }
        }
        .sheet(isPresented: $showAdd) { GoalEditorView(goal: nil) }
        .sheet(isPresented: $showPlanner) { SavingsCoachView() }
        .sheet(item: $paywall) { PaywallView(highlight: $0) }
    }
}

struct GoalCard: View {
    @Environment(AppSettings.self) private var settings
    let goal: SavingsGoal

    private var subtitle: String {
        if goal.isComplete { return "Goal reached" }
        if let monthly = GoalMath.monthlyNeeded(target: goal.target, saved: goal.saved, deadline: goal.targetDate) {
            return "\(settings.format(monthly))/month to reach by \(goal.targetDate!.formatted(.dateTime.month(.abbreviated).year()))"
        }
        return "\(settings.format(goal.target - goal.saved)) to go"
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                ProgressRing(progress: goal.progress, color: Color(hex: goal.colorHex), lineWidth: 7)
                Image(systemName: goal.isComplete ? "checkmark" : goal.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color(hex: goal.colorHex))
            }
            .frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(goal.name).font(.headline)
                Text("\(settings.format(goal.saved)) of \(settings.format(goal.target))")
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                Text(subtitle).font(.caption).foregroundStyle(goal.isComplete ? Theme.positive : .secondary)
            }
            Spacer()
            Text("\(Int(goal.progress * 100))%")
                .font(.title3.bold())
                .foregroundStyle(Color(hex: goal.colorHex))
                .monospacedDigit()
        }
        .card(tint: Color(hex: goal.colorHex))
        .accessibilityElement(children: .combine)
    }
}

struct GoalDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    let goal: SavingsGoal
    @State private var contribution: ContributionSheet.Mode?
    @State private var showEditor = false
    @State private var confirmDelete = false

    private var history: [GoalContribution] { goal.contributions.sorted { $0.date > $1.date } }

    private struct Point: Identifiable {
        let date: Date
        let total: Double
        var id: Date { date }
    }

    private var cumulative: [Point] {
        var running = Decimal.zero
        return goal.contributions.sorted { $0.date < $1.date }.map {
            running += $0.amount
            return Point(date: $0.date, total: running.doubleValue)
        }
    }

    /// The goal's step-by-step plan: whether the user is on track, and the steps to tick off.
    @ViewBuilder
    private func planSection(_ plan: StoredSavingsPlan) -> some View {
        Section {
            let expected = SavingsCoach.expected(startSaved: plan.startSaved, monthly: plan.monthly,
                                                 target: goal.target, start: plan.start)
            let behind = expected - goal.saved
            if behind > 0 {
                Label("\(settings.format(behind)) behind. Add it to catch up.", systemImage: "exclamationmark.circle")
                    .foregroundStyle(Theme.warning)
            } else {
                Label("On track. Keep moving \(settings.format(plan.perPayday)) each payday.", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(Theme.positive)
            }
            ForEach(plan.steps) { item in
                Button { toggle(item.id) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(item.done ? Theme.positive : Color.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.body.weight(.medium))
                                .strikethrough(item.done)
                                .foregroundStyle(item.done ? Color.secondary : Color.primary)
                            if !item.done {
                                Text(item.detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item.done ? .isSelected : [])
            }
        } header: {
            Text("Your plan")
        } footer: {
            Text("\(plan.doneCount) of \(plan.steps.count) steps done. Tap a step when you've done it.")
        }
    }

    private func toggle(_ id: String) {
        guard var plan = goal.plan, let index = plan.steps.firstIndex(where: { $0.id == id }) else { return }
        withAnimation { plan.steps[index].done.toggle() }
        goal.plan = plan
        try? context.save()
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    ZStack {
                        ProgressRing(progress: goal.progress, color: Color(hex: goal.colorHex), lineWidth: 14)
                        VStack(spacing: 2) {
                            Text("\(Int(goal.progress * 100))%").font(.system(size: 34, weight: .bold, design: .rounded))
                            Text("saved").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 160, height: 160)
                    MoneyText(amount: goal.saved).font(.title2.bold())
                    Text("of \(settings.format(goal.target))").foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button { contribution = .deposit } label: { Label("Add money", systemImage: "plus").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent)
                        Button { contribution = .withdrawal } label: { Label("Withdraw", systemImage: "minus").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered)
                            .disabled(goal.saved <= 0)
                    }
                    .controlSize(.large)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            if let plan = goal.plan, !goal.isComplete {
                planSection(plan)
            }

            Section("Details") {
                LabeledContent("Remaining", value: settings.format(max(goal.target - goal.saved, 0)))
                if let date = goal.targetDate {
                    LabeledContent("Target date", value: date.formatted(date: .abbreviated, time: .omitted))
                    if let monthly = GoalMath.monthlyNeeded(target: goal.target, saved: goal.saved, deadline: date), monthly > 0 {
                        LabeledContent("Save each month", value: settings.format(monthly))
                    }
                }
            }

            if cumulative.count > 1 {
                Section("Progress") {
                    Chart {
                        ForEach(cumulative) { point in
                            AreaMark(x: .value("Date", point.date), y: .value("Saved", point.total))
                                .foregroundStyle(Color(hex: goal.colorHex).opacity(0.2).gradient)
                                .interpolationMethod(.monotone)
                            LineMark(x: .value("Date", point.date), y: .value("Saved", point.total))
                                .foregroundStyle(Color(hex: goal.colorHex))
                                .interpolationMethod(.monotone)
                        }
                        RuleMark(y: .value("Target", goal.target.doubleValue))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(.secondary)
                    }
                    .chartYAxis {
                        AxisMarks { value in
                            AxisGridLine()
                            AxisValueLabel { if let v = value.as(Double.self) { Text(settings.compact(Decimal(v))) } }
                        }
                    }
                    .frame(height: 180)
                    .padding(.vertical, 8)
                }
            }

            Section("History") {
                if history.isEmpty { Text("No deposits yet.").foregroundStyle(.secondary) }
                ForEach(history) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.note.isEmpty ? (item.amount >= 0 ? "Deposit" : "Withdrawal") : item.note)
                            Text(item.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        MoneyText(amount: item.amount.magnitudeValue, kind: item.amount >= 0 ? .income : .expense)
                    }
                }
                .onDelete { offsets in
                    for index in offsets { context.delete(history[index]) }
                    try? context.save()
                }
            }
        }
        .navigationTitle(goal.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Edit Goal", systemImage: "pencil") { showEditor = true }
                if settings.homePlanGoalID == goal.id {
                    Button("Remove from Home", systemImage: "eye.slash") { settings.homePlanGoalID = nil }
                } else {
                    Button("Show on Home", systemImage: "house") { settings.homePlanGoalID = goal.id }
                }
                Button("Delete Goal", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        .sheet(item: $contribution) { mode in ContributionSheet(goal: goal, mode: mode) }
        .sheet(isPresented: $showEditor) { GoalEditorView(goal: goal) }
        .confirmationDialog("Delete \(goal.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Goal", role: .destructive) {
                if settings.homePlanGoalID == goal.id { settings.homePlanGoalID = nil }
                context.delete(goal)
                try? context.save()
                dismiss()
            }
        } message: {
            Text("This removes the goal and its history. Money in your real accounts isn't affected.")
        }
    }
}

struct ContributionSheet: View {
    enum Mode: String, Identifiable {
        case deposit, withdrawal
        var id: String { rawValue }
    }

    let goal: SavingsGoal
    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @State private var amount: Decimal = 0
    @State private var date = Date.now
    @State private var note = ""

    private var isValid: Bool { amount > 0 && (mode == .deposit || amount <= goal.saved) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CurrencyField(title: "Amount", value: $amount, currencyCode: settings.currencyCode)
                        .font(.title2.weight(.semibold))
                    DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                    TextField("Note (optional)", text: $note)
                } footer: {
                    if mode == .withdrawal && amount > goal.saved {
                        Text("You can withdraw up to \(settings.format(goal.saved)).").foregroundStyle(Theme.negative)
                    } else {
                        Text("This records progress in the app only. It doesn't move real money.")
                    }
                }
            }
            .navigationTitle(mode == .deposit ? "Add Money" : "Withdraw")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let item = GoalContribution(amount: mode == .deposit ? amount : -amount, date: date,
                                                    note: String(note.trimmingCharacters(in: .whitespaces).prefix(200)))
                        context.insert(item)
                        item.goal = goal
                        try? context.save()
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
