import BackgroundTasks
import Foundation

/// Periodically syncs linked banks while the app is in the background.
/// iOS decides the exact timing based on how often the app is used.
enum BackgroundRefresh {
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "com.example.budget") + ".refresh" }

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            schedule()
            let work = Task { @MainActor in
                guard AuthService.shared.isSignedIn else { return }
                await BankSyncService.shared.sync(context: Persistence.container.mainContext)
            }
            task.expirationHandler = { work.cancel() }
            Task {
                await work.value
                task.setTaskCompleted(success: !work.isCancelled)
            }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}
