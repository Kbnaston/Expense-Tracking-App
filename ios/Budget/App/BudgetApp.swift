import SwiftData
import SwiftUI
import UIKit
import UserNotifications

@main
struct BudgetApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings = AppSettings.shared
    @State private var lock = AppLock(settings: AppSettings.shared)
    @State private var auth = AuthService.shared
    @State private var bankSync = BankSyncService.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(lock)
                .environment(auth)
                .environment(bankSync)
                .onOpenURL { url in GoogleSignInFlow.handle(url) }
                .preferredColorScheme(settings.appearance.colorScheme)
                .tint(Theme.accent)
        }
        .modelContainer(Persistence.container)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BackgroundRefresh.register()
        return true
    }

    /// Show alerts as banners even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
