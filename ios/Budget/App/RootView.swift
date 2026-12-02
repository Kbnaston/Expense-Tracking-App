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
    /// The privacy cover is only for leaving the app (the app switcher, going home). Opening or
    /// coming back to the app also passes through "inactive", and covering it then just adds a delay.
    @State private var shieldUp = false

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
            } else if settings.privacyShieldEnabled && shieldUp {
                PrivacyShieldView()
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: lock.isLocked)
        .animation(.easeInOut(duration: 0.25), value: settings.needsOnboarding)
        .task {
            DefaultData.seedIfNeeded(context)
            AccountStyle.assignMissingColors(context)
            payDueBills()
        }
        .onChange(of: scenePhase) { old, phase in
            shieldUp = phase == .background || (phase == .inactive && old == .active)
            lock.scenePhaseChanged(phase)
            if phase == .active { payDueBills() }
            if phase == .background {
                DataService.clearExports()
            }
        }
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
    @Environment(AppSettings.self) private var settings
    @Environment(PlusStore.self) private var plus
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
        // Offered once, straight after the setup questions, when the plan is fresh.
        .sheet(isPresented: Binding(get: { settings.plusOfferPending && !plus.isPlus },
                                    set: { if !$0 { settings.plusOfferPending = false } })) { PaywallView() }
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
