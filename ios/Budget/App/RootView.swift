import SwiftData
import SwiftUI
import UIKit

enum AppTab: Hashable {
    /// `add` is the center + button: it opens Quick Add instead of switching tabs.
    case home, accounts, add, plan, you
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
        .task { DefaultData.seedIfNeeded(context) }
        .onChange(of: scenePhase) { _, phase in
            lock.scenePhaseChanged(phase)
            if phase == .background {
                BackgroundRefresh.schedule()
                DataService.clearExports()
            }
        }
    }
}

struct MainTabView: View {
    @Environment(BankSyncService.self) private var bankSync
    @Environment(AuthService.self) private var auth
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .home
    @State private var planSection: PlanSection = .budgets
    @State private var showQuickAdd = false

    private static let addIcon: UIImage = {
        let config = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        let image = UIImage(systemName: "plus.circle.fill", withConfiguration: config) ?? UIImage()
        return image.withTintColor(UIColor(Theme.accent), renderingMode: .alwaysOriginal)
    }()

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
                    // Always coral, even when not selected, so the + stands out.
                    Label {
                        Text("Add")
                    } icon: {
                        Image(uiImage: Self.addIcon)
                    }
                }
                .tag(AppTab.add)
                .accessibilityLabel("Add a transaction")
            PlanView(section: $planSection)
                .tabItem { Label("Plan", systemImage: "square.grid.2x2") }
                .tag(AppTab.plan)
            SettingsView(isTab: true)
                .tabItem { Label("You", systemImage: "person") }
                .tag(AppTab.you)
        }
        .sheet(isPresented: $showQuickAdd) { QuickAddView() }
        .task {
            await auth.refreshProfile()
            await bankSync.syncIfStale(context: context)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await bankSync.syncIfStale(context: context) } }
        }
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
