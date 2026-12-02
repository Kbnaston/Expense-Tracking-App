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
    @State private var plus = PlusStore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(lock)
                .environment(auth)
                .environment(plus)
                .task { plus.start() }
                .onOpenURL { url in GoogleSignInFlow.handle(url) }
                .tint(Theme.accent)
                // UIKit-drawn controls (menus, pickers, alerts) take their colour from the window.
                .onAppear {
                    Self.applyWindowTint(settings.accentTheme)
                    Self.applyWindowStyle(settings.appearance)
                }
                .onChange(of: settings.accentTheme) { _, theme in Self.applyWindowTint(theme) }
                // Set light/dark on the window itself so sheets that are already open (like Settings) switch too.
                .onChange(of: settings.appearance) { _, appearance in Self.applyWindowStyle(appearance) }
        }
        .modelContainer(Persistence.container)
    }

    private static func applyWindowStyle(_ appearance: Appearance) {
        let style: UIUserInterfaceStyle = switch appearance {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }

    private static func applyWindowTint(_ theme: AccentTheme) {
        let color = UIColor(theme.color)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.tintColor = color }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// Show alerts as banners even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
