import Foundation
import Observation
import SwiftData
import UIKit

/// Saves the signed-in user's data to their Pebble account and brings it back on other
/// devices. The whole app is saved as one snapshot with a version number; the server
/// refuses an upload based on an older version, so two devices never silently overwrite
/// each other. When both this iPhone and the account have changed, the user chooses.
@Observable
@MainActor
final class CloudSync {
    static let shared = CloudSync()

    enum Status: Equatable {
        case idle
        case syncing
        case upToDate
        case offline
        case failed(String)
    }

    /// Both this iPhone and the account have data, and they differ.
    struct Choice: Identifiable, Equatable {
        let id = UUID()
        let serverVersion: Int
        let savedAt: Date?
        let device: String?
    }

    private(set) var status: Status = .idle
    private(set) var lastSavedAt: Date?
    var pendingChoice: Choice?

    private let api = APIClient.shared
    private let defaults = UserDefaults.standard
    @ObservationIgnored private var saveObserver: NSObjectProtocol?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var runAgain = false

    private enum Key {
        static let userID = "sync.userID"
        static let version = "sync.version"
        static let fingerprint = "sync.fingerprint"
        static let savedAt = "sync.savedAt"
    }

    private var context: ModelContext { Persistence.container.mainContext }
    private var settings: AppSettings { AppSettings.shared }
    private var auth: AuthService { AuthService.shared }

    init() {
        lastSavedAt = defaults.object(forKey: Key.savedAt) as? Date
    }

    /// Watches for changes so they're saved to the account shortly after they happen.
    func start() {
        guard saveObserver == nil else { return }
        saveObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleSync() }
        }
    }

    /// Waits for a pause in edits, then saves.
    func scheduleSync(after seconds: Double = 3) {
        guard auth.isSignedIn else { return }
        debounce?.cancel()
        debounce = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await sync()
        }
    }

    /// Brings this iPhone and the account in line: downloads newer data, uploads local changes,
    /// or asks the user when both changed.
    func sync() async {
        // Nothing is uploaded until the user has accepted the current Privacy Policy.
        guard auth.isSignedIn, auth.isBackendConfigured, !settings.needsOnboarding, pendingChoice == nil else { return }
        if isRunning { runAgain = true; return }
        isRunning = true
        status = .syncing
        defer {
            isRunning = false
            if runAgain { runAgain = false; Task { await sync() } }
        }

        do {
            if auth.profile == nil { await auth.refreshProfile() }
            guard let userID = auth.profile?.id else { status = .offline; return }
            if defaults.string(forKey: Key.userID) != userID {
                // A different account from last time: start fresh for this one.
                resetState()
                defaults.set(userID, forKey: Key.userID)
            }

            let local = try AppSnapshot.capture(context, settings: settings)
            let fingerprint = try local.fingerprint()
            let lastFingerprint = defaults.string(forKey: Key.fingerprint)
            let changedHere = fingerprint != lastFingerprint
            let lastVersion = defaults.integer(forKey: Key.version)
            let remote: RemoteStatus = try await api.request("GET", "me/data/status")

            if remote.version == lastVersion {
                if changedHere, local.hasUserData || remote.version > 0 {
                    try await upload(local, fingerprint: fingerprint, baseVersion: remote.version)
                }
            } else if remote.version == 0 {
                // Nothing saved to the account (new account, or the saved copy was removed).
                if local.hasUserData {
                    try await upload(local, fingerprint: fingerprint, baseVersion: 0)
                } else {
                    defaults.set(0, forKey: Key.version)
                }
            } else if !local.hasUserData || (lastFingerprint != nil && !changedHere) {
                // The account is newer and this iPhone has nothing new: take the account's copy.
                try await download()
            } else {
                pendingChoice = Choice(serverVersion: remote.version, savedAt: remote.date, device: remote.device)
                status = .idle
                return
            }
            status = .upToDate
        } catch let error as APIError {
            if case .server(409, _, _) = error {
                runAgain = true // changed elsewhere in the meantime: look again
                status = .idle
            } else if case .offline = error {
                status = .offline
            } else if case .transport = error {
                status = .offline
            } else if case .unauthorized = error {
                status = .idle
            } else {
                status = .failed(error.localizedDescription)
            }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// Saves now, even while the app is closing.
    func syncBeforeBackground() {
        guard auth.isSignedIn else { return }
        debounce?.cancel()
        var taskID = UIBackgroundTaskIdentifier.invalid
        taskID = UIApplication.shared.beginBackgroundTask(withName: "Save to account") {
            UIApplication.shared.endBackgroundTask(taskID)
        }
        Task {
            await sync()
            UIApplication.shared.endBackgroundTask(taskID)
        }
    }

    /// The user's answer when both this iPhone and the account have changed.
    func resolve(_ choice: Choice, useAccount: Bool) async {
        pendingChoice = nil
        status = .syncing
        do {
            if useAccount {
                try await download()
            } else {
                let local = try AppSnapshot.capture(context, settings: settings)
                try await upload(local, fingerprint: try local.fingerprint(), baseVersion: choice.serverVersion)
            }
            status = .upToDate
        } catch {
            status = .failed(error.localizedDescription)
            // The account may have changed again; look once more.
            Task { await sync() }
        }
    }

    func signedOut() {
        debounce?.cancel()
        pendingChoice = nil
        status = .idle
    }

    /// After the account is deleted there's nothing to sync with.
    func accountDeleted() {
        signedOut()
        resetState()
        defaults.removeObject(forKey: Key.userID)
    }

    // MARK: Transfers

    private func upload(_ snapshot: AppSnapshot, fingerprint: String, baseVersion: Int) async throws {
        let saved: Saved = try await api.request(
            "PUT", "me/data", body: Upload(baseVersion: baseVersion, device: UIDevice.current.model, data: snapshot))
        remember(version: saved.version, fingerprint: fingerprint)
    }

    private func download() async throws {
        let remote: Download = try await api.request("GET", "me/data")
        try remote.data.restore(into: context, settings: settings)
        DefaultData.seedIfNeeded(context)
        NotificationManager.shared.rescheduleAll(context: context)
        let restored = try AppSnapshot.capture(context, settings: settings)
        remember(version: remote.version, fingerprint: try restored.fingerprint())
    }

    private func remember(version: Int, fingerprint: String) {
        defaults.set(version, forKey: Key.version)
        defaults.set(fingerprint, forKey: Key.fingerprint)
        lastSavedAt = .now
        defaults.set(lastSavedAt, forKey: Key.savedAt)
    }

    private func resetState() {
        defaults.removeObject(forKey: Key.version)
        defaults.removeObject(forKey: Key.fingerprint)
        defaults.removeObject(forKey: Key.savedAt)
        lastSavedAt = nil
    }

    // MARK: Server types

    private struct RemoteStatus: Decodable {
        let version: Int
        let updatedAt: String?
        let device: String?
        var date: Date? {
            guard let updatedAt else { return nil }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.date(from: updatedAt)
        }
    }

    private struct Download: Decodable {
        let version: Int
        let data: AppSnapshot
    }

    private struct Upload: Encodable {
        let baseVersion: Int
        let device: String
        let data: AppSnapshot
    }

    private struct Saved: Decodable {
        let version: Int
    }
}
