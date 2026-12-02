import SwiftData
import SwiftUI
import UIKit
import UserNotifications

/// A few quick questions (name, pay, fixed costs, what they spend on, a goal) so a new
/// user's budget is personal from the start. Also opened from settings to redo it.
struct PersonalSetupView: View {
    enum Step: Int, CaseIterable {
        case name, pay, fixed, spending, goal, alerts, plan
    }

    /// True when opened from settings by someone already using the app.
    var isEditing = false
    let onFinish: () -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(\.modelContext) private var context
    @Query(sort: \BudgetCategory.sortOrder) private var categories: [BudgetCategory]
    @State private var step: Step = .name
    @State private var answers = PersonalSetup.Answers()
    @State private var loaded = false
    @FocusState private var nameFocused: Bool
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                    .tint(Theme.accent)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                Form { content }
                    .themedListBackground()
                    .scrollDismissesKeyboard(.interactively)
                    .animation(.snappy, value: step)
                buttons
            }
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isEditing ? "Cancel" : "Skip for now") { onFinish() }
                }
            }
        }
        .onAppear(perform: load)
    }

    // MARK: Steps

    @ViewBuilder private var content: some View {
        switch step {
        case .name: nameStep
        case .pay: payStep
        case .fixed: fixedStep
        case .spending: spendingStep
        case .goal: goalStep
        case .alerts: alertsStep
        case .plan: planStep
        }
    }

    private var nameStep: some View {
        Group {
            question("What should we call you?", "Pebble works without an account, so a name makes it feel like yours.")
            Section {
                TextField("Your first name", text: $answers.name)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.next)
                    .focused($nameFocused)
                    .onSubmit { move(1) }
                    .font(.title3)
            }
        }
        .onAppear { if !isEditing { nameFocused = true } }
    }

    private var payStep: some View {
        Group {
            question(greeting + "How much do you take home each month?",
                     "What lands in your account after tax. Pebble uses it to work out what you can spend and save.")
            Section {
                CurrencyField(title: "Monthly take-home pay", value: $answers.income, currencyCode: settings.currencyCode)
                    .font(.title3)
                Picker("Currency", selection: Binding(get: { settings.currencyCode }, set: { settings.currencyCode = $0 })) {
                    ForEach(currencyOptions, id: \.self) { Text("\($0) (\(CurrencyInfo.symbol(for: $0)))").tag($0) }
                }
            } footer: {
                Text("Paid weekly or fortnightly? Add up a month's worth. Not sure yet? Leave it empty and add it later in Plan › Budgets.")
            }
        }
    }

    private var fixedStep: some View {
        Group {
            question("What are your fixed costs?", "Amounts that go out every month no matter what. Leave any you don't have empty.")
            Section {
                ForEach(PersonalSetup.fixedQuestions, id: \.key) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                            Text(item.example).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        SmallAmountField(value: fixedBinding(item.key), currencyCode: settings.currencyCode)
                    }
                }
            } footer: {
                let total = answers.fixed.values.reduce(0, +)
                if total > 0 { Text("About \(settings.format(total)) a month in total.") }
            }
        }
    }

    private var spendingStep: some View {
        Group {
            question("What do you usually spend on?", "Pick everything that applies. Pebble gives each one its own budget.")
            Section {
                let columns = [GridItem(.adaptive(minimum: 140), spacing: 10)]
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(everydayCategories) { category in
                        let selected = answers.spendKeys.contains(category.key ?? "")
                        Button {
                            withAnimation(.snappy) {
                                guard let key = category.key else { return }
                                if selected { answers.spendKeys.remove(key) } else { answers.spendKeys.insert(key) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: category.symbol)
                                    .foregroundStyle(selected ? .white : Color(hex: category.colorHex))
                                Text(category.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 11)
                            .foregroundStyle(selected ? .white : .primary)
                            .background(selected ? Color(hex: category.colorHex) : Theme.background,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var goalStep: some View {
        Group {
            question("Are you saving for something?", "Pebble sets aside what it needs each month before your everyday budgets.")
            Section {
                Picker("Goal", selection: $answers.goal) {
                    Text(isEditing ? "No new goal" : "Not right now").tag(SavingsCoach.GoalKind?.none)
                    ForEach(SavingsCoach.GoalKind.allCases) { kind in
                        Label(kind.label, systemImage: kind.symbol).tag(Optional(kind))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if answers.goal != nil {
                Section("How much do you need?") {
                    CurrencyField(title: "Goal amount", value: $answers.goalTarget, currencyCode: settings.currencyCode)
                        .font(.title3)
                    LabeledContent("Already saved") {
                        SmallAmountField(value: $answers.goalSaved, currencyCode: settings.currencyCode)
                    }
                }
                Section {
                    Picker("By when", selection: $answers.goalMonths) {
                        ForEach(PersonalSetup.timeframes, id: \.self) { months in
                            Text(months < 12 ? "\(months) mo" : months == 12 ? "1 year" : "\(months / 12) years").tag(months)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("By when?")
                } footer: {
                    if answers.hasGoal {
                        Text("That's about \(settings.format(currentPlan.goalMonthly)) a month.")
                    }
                }
            }
        }
    }

    private var alertsStep: some View {
        @Bindable var settings = settings
        return Group {
            question("Want Pebble to give you a heads-up?",
                     "Notifications are optional. Pick the ones you'd like; you can change them any time in settings.")
            Section {
                Toggle(isOn: Binding(get: { notificationsOn }, set: setNotifications)) {
                    Label("Turn on notifications", systemImage: "bell.badge.fill")
                        .font(.headline)
                }
                if notificationStatus == .denied {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notifications are turned off for Pebble in iPhone Settings.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.warning)
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            Link("Open iPhone Settings", destination: url).font(.subheadline.weight(.medium))
                        }
                    }
                }
            }
            Section {
                    alertToggle("Budget alerts", "chart.pie.fill", .orange, $settings.budgetAlertsEnabled,
                                "A category reaches \(Int(settings.budgetWarningThreshold * 100))% of its monthly budget, and if it goes over.")
                    alertToggle("Bill & subscription reminders", "calendar.badge.clock", .blue, $settings.billRemindersEnabled,
                                "A bill or subscription is due in a couple of days. Arrives at 9 AM.")
                    alertToggle("Money taken out automatically", "arrow.down.circle.fill", .purple, $settings.deductionAlertsEnabled,
                                "An autopay bill is taken on its due date, or an Apple Pay purchase is added, with the new balance.")
                    alertToggle("Unusual spending", "exclamationmark.triangle.fill", .red, $settings.rapidPurchaseAlertsEnabled,
                                "You log 3 or more purchases within 10 minutes, or 8 or more in one day.")
            } header: {
                Text("Notify me when…")
            } footer: {
                if !notificationsOn && notificationStatus != .denied {
                    Text("Turn on notifications above to choose which ones you get.")
                }
            }
        }
        .task { notificationStatus = await NotificationManager.shared.authorizationStatus() }
    }

    private var planStep: some View {
        let plan = currentPlan
        let budget = plan.budget
        return Group {
            question(answers.trimmedName.isEmpty ? "Here's your starting budget" : "Here's your starting budget, \(answers.trimmedName)",
                     "Every number can be changed later in Plan › Budgets.")
            if answers.income > 0 {
                Section {
                    row("Take-home pay", budget.income, color: Theme.positive)
                    if plan.fixedTotal > 0 { row("Fixed costs", -plan.fixedTotal) }
                    if plan.goalMonthly > 0, let goal = answers.goal { row("Saving for \(goal.defaultName.lowercased())", -plan.goalMonthly, color: Theme.accent) }
                    if budget.everydayTotal > 0 { row("Everyday budgets", -budget.everydayTotal) }
                    if budget.spare > 0 { row("Cushion for surprises", budget.spare, color: .secondary) }
                } header: {
                    Text("Your month")
                } footer: {
                    if plan.doesntFit {
                        Text("Your fixed costs and goal come to more than your pay. Go back and give the goal more time or lower an amount.")
                            .foregroundStyle(Theme.warning)
                    } else if budget.everydayTotal > 0 {
                        Text("That's about \(settings.format(budget.daily)) a day for everyday spending.")
                    }
                }
                if !budget.lines.isEmpty {
                    Section("Everyday budgets each month") {
                        ForEach(budget.lines) { line in
                            if let category = categories.first(where: { $0.id == line.categoryID }) {
                                LabeledContent {
                                    Text(settings.format(line.cap)).monospacedDigit()
                                } label: {
                                    Label {
                                        Text(category.name)
                                    } icon: {
                                        Image(systemName: category.symbol).foregroundStyle(Color(hex: category.colorHex))
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                Section {
                    Label("Add your take-home pay any time in Plan › Budgets and Pebble will suggest budgets for you.",
                          systemImage: "info.circle")
                        .font(.subheadline)
                }
            }
            if !isEditing {
                Section {
                    Label {
                        Text("You can edit any of this, or go through these questions again, any time in Settings. Tap your profile picture on Home, then your name.")
                    } icon: {
                        Image(systemName: "arrow.counterclockwise.circle.fill").foregroundStyle(Theme.accent)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    // MARK: Pieces

    private func question(_ title: String, _ subtitle: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title2.bold())
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 12, leading: 4, bottom: 4, trailing: 4))
        }
    }

    private func row(_ title: String, _ amount: Decimal, color: Color = .primary) -> some View {
        LabeledContent(title) {
            Text(amount < 0 ? "−\(settings.format(-amount))" : settings.format(amount))
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if step != .name {
                Button { move(-1) } label: { Text("Back").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
            Button {
                if step == .plan { finish() } else { move(1) }
            } label: {
                Text(step == .plan ? (isEditing ? "Save" : "Start using Pebble") : nextTitle).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(step == .plan && currentPlan.doesntFit)
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.background)
    }

    private func alertToggle(_ title: String, _ symbol: String, _ color: Color, _ isOn: Binding<Bool>, _ detail: String) -> some View {
        // Shown off and greyed out until notifications are turned on.
        Toggle(isOn: Binding(get: { notificationsOn && isOn.wrappedValue }, set: { isOn.wrappedValue = $0 })) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
        .disabled(!notificationsOn)
    }

    /// On when iOS allows notifications and at least one kind is switched on. Off until the user says yes.
    private var notificationsOn: Bool {
        notificationsAllowed && (settings.budgetAlertsEnabled || settings.billRemindersEnabled
            || settings.deductionAlertsEnabled || settings.rapidPurchaseAlertsEnabled)
    }

    private func setNotifications(_ on: Bool) {
        if on {
            Task {
                // Ask iOS straight away, so the answer is clear before the user moves on.
                _ = await NotificationManager.shared.requestAuthorization()
                notificationStatus = await NotificationManager.shared.authorizationStatus()
                guard notificationsAllowed else { return }
                setAllAlerts(true)
            }
        } else {
            setAllAlerts(false)
        }
    }

    private var notificationsAllowed: Bool {
        [.authorized, .provisional, .ephemeral].contains(notificationStatus)
    }

    private func setAllAlerts(_ on: Bool) {
        withAnimation(.snappy) {
            settings.budgetAlertsEnabled = on
            settings.billRemindersEnabled = on
            settings.deductionAlertsEnabled = on
            settings.rapidPurchaseAlertsEnabled = on
        }
    }

    private var nextTitle: String {
        switch step {
        case .name: answers.trimmedName.isEmpty ? "Skip" : "Next"
        case .pay: answers.income > 0 ? "Next" : "Skip"
        case .goal: answers.goal == nil ? "Skip" : "Next"
        case .spending: answers.spendKeys.isEmpty ? "Skip" : "Next"
        default: "Next"
        }
    }

    private var greeting: String {
        answers.trimmedName.isEmpty ? "" : "Nice to meet you, \(answers.trimmedName)! "
    }

    private var everydayCategories: [BudgetCategory] {
        PersonalSetup.everydayKeys.compactMap { key in categories.first { $0.key == key } }
    }

    private var currencyOptions: [String] {
        CurrencyInfo.common.contains(settings.currencyCode) ? CurrencyInfo.common : [settings.currencyCode] + CurrencyInfo.common
    }

    private var currentPlan: PersonalSetup.Plan {
        let days = Calendar.current.range(of: .day, in: .month, for: .now)?.count ?? 30
        return PersonalSetup.plan(answers, categories: categories.compactMap { c in c.key.map { (c.id, $0) } }, daysInMonth: days)
    }

    private func fixedBinding(_ key: String) -> Binding<Decimal> {
        Binding(get: { answers.fixed[key] ?? 0 }, set: { answers.fixed[key] = $0 })
    }

    // MARK: Actions

    private func move(_ delta: Int) {
        nameFocused = false
        if let next = Step(rawValue: step.rawValue + delta) {
            withAnimation(.snappy) { step = next }
        }
    }

    /// When redoing the questions, start from what the user told Pebble before.
    private func load() {
        guard !loaded else { return }
        loaded = true
        DefaultData.seedIfNeeded(context)
        guard isEditing else { return }
        answers.name = settings.userName
        answers.income = settings.monthlyIncome ?? 0
        for item in PersonalSetup.fixedQuestions {
            if let limit = categories.first(where: { $0.key == item.key })?.monthlyLimit { answers.fixed[item.key] = limit }
        }
        let budgeted = Set(categories.filter { $0.monthlyLimit != nil }.compactMap(\.key)).intersection(PersonalSetup.everydayKeys)
        if !budgeted.isEmpty { answers.spendKeys = budgeted }
    }

    private func finish() {
        PersonalSetup.apply(answers, plan: currentPlan, context: context, settings: settings)
        // Didn't turn notifications on: keep every kind off, so Pebble doesn't ask again.
        if !notificationsAllowed { setAllAlerts(false) }
        // Bill reminders follow the switch chosen above.
        NotificationManager.shared.rescheduleAll(context: context)
        if !isEditing { settings.plusOfferPending = true }
        onFinish()
    }
}

/// A right-aligned amount with its currency symbol right next to it, for rows with a label.
private struct SmallAmountField: View {
    @Binding var value: Decimal
    let currencyCode: String

    var body: some View {
        HStack(spacing: 3) {
            Spacer(minLength: 0)
            Text(CurrencyInfo.symbol(for: currencyCode)).foregroundStyle(.secondary)
            TextField("0", value: Binding<Decimal?>(get: { value == 0 ? nil : value }, set: { value = $0 ?? 0 }),
                      format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .fixedSize()
        }
        .frame(maxWidth: 140)
    }
}
