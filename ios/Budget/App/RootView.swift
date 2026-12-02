import SwiftData
import SwiftUI
import UIKit

enum AppTab: Hashable {
    /// `add` is the center + button: it opens Quick Add instead of switching tabs.
    case home, accounts, add, plan, insights
}

/// The three parts of the Plan tab.
enum PlanSection: String, CaseIterable, Identifiable {
    case budgets = "Budgets", bills = "Bills", goals = "Goals"
    var id: String { rawValue }
}

struct RootView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context

    var body: some View {
        ZStack {
            if settings.needsOnboarding {
                OnboardingView()
                    .transition(.opacity)
            } else {
                MainTabView()
            }

            if lock.isLocked {
                LockView()
                    .transition(.opacity)
                    .zIndex(2)
            } else if settings.privacyShieldEnabled && scenePhase != .active {
                PrivacyShieldView()
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: lock.isLocked)
        .animation(.easeInOut(duration: 0.25), value: settings.needsOnboarding)
        .task {
            DefaultData.seedIfNeeded(context)
            AccountStyle.assignMissingColors(context)
            CloudSync.shared.start()
            await syncThenPayBills()
        }
        .onChange(of: scenePhase) { _, phase in
            lock.scenePhaseChanged(phase)
            if phase == .active { Task { await syncThenPayBills() } }
            if phase == .background {
                DataService.clearExports()
                CloudSync.shared.syncBeforeBackground()
            }
        }
        .confirmationDialog("Your data is different on another device",
                            isPresented: Binding(get: { sync.pendingChoice != nil && !lock.isLocked },
                                                 set: { if !$0 { sync.pendingChoice = nil } }),
                            titleVisibility: .visible, presenting: sync.pendingChoice) { choice in
            Button("Use my account's data") { Task { await sync.resolve(choice, useAccount: true) } }
            Button("Keep this \(UIDevice.current.model)'s data") { Task { await sync.resolve(choice, useAccount: false) } }
            Button("Decide later", role: .cancel) {}
        } message: { choice in
            let when = choice.savedAt.map { " was last saved \($0.formatted(.relative(presentation: .named)))" } ?? " has newer changes"
            Text("Your account\(when)\(choice.device.map { " from an \($0)" } ?? ""), and this \(UIDevice.current.model) has changes too. Choose which to keep. The other is replaced.")
        }
    }

    private var sync: CloudSync { CloudSync.shared }

    /// Gets the latest data from the account first, so bills aren't paid twice on two devices.
    private func syncThenPayBills() async {
        if AuthService.shared.isSignedIn { await CloudSync.shared.sync() }
        payDueBills()
    }
}

extension RootView {
    /// Takes autopay bills that have fallen due out of their accounts.
    func payDueBills() {
        let paid = BillAutopay.run(context: context)
        if !paid.isEmpty { BudgetAlertEngine.evaluate(context: context, newEntries: paid) }
    }
}

struct MainTabView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .home
    @State private var planSection: PlanSection = .budgets
    @State private var showQuickAdd = false

    /// Tab bars draw item images themselves, so the + is pre-tinted with the current accent.
    private var addIcon: UIImage {
        let config = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        let image = UIImage(systemName: "plus.circle.fill", withConfiguration: config) ?? UIImage()
        return image.withTintColor(UIColor(Theme.accent), renderingMode: .alwaysOriginal)
    }

    /// Tapping the center + opens Quick Add and leaves you on the tab you were on.
    private var selection: Binding<AppTab> {
        Binding(get: { tab }, set: { newTab in
            if newTab == .add { showQuickAdd = true } else { tab = newTab }
        })
    }

    var body: some View {
        TabView(selection: selection) {
            DashboardView(selectedTab: $tab, planSection: $planSection)
                .tabItem { Label("Home", systemImage: "house") }
                .tag(AppTab.home)
            NavigationStack { AccountsView() }
                .tabItem { Label("Accounts", systemImage: "building.columns") }
                .tag(AppTab.accounts)
            Color.clear
                .tabItem {
                    // Always the theme colour, even when not selected, so the + stands out.
                    Label {
                        Text("Add")
                    } icon: {
                        Image(uiImage: addIcon)
                    }
                }
                .tag(AppTab.add)
                .accessibilityLabel("Add a transaction")
            PlanView(section: $planSection)
                .tabItem { Label("Plan", systemImage: "square.grid.2x2") }
                .tag(AppTab.plan)
            NavigationStack { InsightsView() }
                .tabItem { Label("Insights", systemImage: "chart.bar.xaxis") }
                .tag(AppTab.insights)
        }
        .sheet(isPresented: $showQuickAdd) { QuickAddView() }
        .task { await auth.refreshProfile() }
    }
}

/// Budgets, Bills and Goals in one tab, switched with a segmented control.
struct PlanView: View {
    @Binding var section: PlanSection

    var body: some View {
        NavigationStack {
            Group {
                switch section {
                case .budgets: BudgetsView()
                case .bills: BillsView()
                case .goals: GoalsView()
                }
            }
            .background(Theme.background)
            .navigationTitle("Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Section", selection: $section) {
                        ForEach(PlanSection.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }
            }
        }
    }
}
