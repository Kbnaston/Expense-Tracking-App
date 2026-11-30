import SwiftData
import SwiftUI

enum AppTab: Hashable {
    case home, activity, budgets, bills, goals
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

    var body: some View {
        TabView(selection: $tab) {
            DashboardView(selectedTab: $tab)
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)
            TransactionsView()
                .tabItem { Label("Activity", systemImage: "list.bullet.rectangle.portrait.fill") }
                .tag(AppTab.activity)
            BudgetsView()
                .tabItem { Label("Budgets", systemImage: "chart.pie.fill") }
                .tag(AppTab.budgets)
            BillsView()
                .tabItem { Label("Bills", systemImage: "calendar") }
                .tag(AppTab.bills)
            GoalsView()
                .tabItem { Label("Goals", systemImage: "target") }
                .tag(AppTab.goals)
        }
        .task {
            await auth.refreshProfile()
            await bankSync.syncIfStale(context: context)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await bankSync.syncIfStale(context: context) } }
        }
    }
}
