import Foundation
import LocalAuthentication
import Observation
import Security
import SwiftUI

// MARK: - Biometrics

enum BiometricAuthenticator {
    static var biometryType: LABiometryType {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType
    }

    static var label: String {
        switch biometryType {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: "Passcode"
        }
    }

    static var symbol: String {
        switch biometryType {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "lock.fill"
        }
    }

    /// Whether the device has a passcode (and optionally biometrics) set up.
    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// Face ID / Touch ID with automatic fallback to the device passcode.
    static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}

// MARK: - App lock

@Observable
@MainActor
final class AppLock {
    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    @ObservationIgnored private var backgroundedAt: Date?
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
        self.isLocked = settings.appLockEnabled
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            if backgroundedAt == nil { backgroundedAt = .now }
        case .active:
            if let since = backgroundedAt, settings.appLockEnabled,
               Date.now.timeIntervalSince(since) >= Double(settings.lockGracePeriod) {
                isLocked = true
            }
            backgroundedAt = nil
        default:
            break
        }
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        if await BiometricAuthenticator.authenticate(reason: "Unlock to view your finances.") {
            isLocked = false
        }
    }
}

// MARK: - Keychain

/// Thin wrapper over the iOS Keychain. Items never sync to iCloud and never
/// migrate to another device via backups (`ThisDeviceOnly`).
enum Keychain {
    private static let service = (Bundle.main.bundleIdentifier ?? "Budget") + ".secure"

    private static func baseQuery(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }

    @discardableResult
    static func set(_ data: Data, for key: String) -> Bool {
        SecItemDelete(baseQuery(key) as CFDictionary)
        var query = baseQuery(key)
        query[kSecValueData as String] = data
        // Readable after first unlock so background refresh can sync.
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func data(for key: String) -> Data? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(_ key: String) {
        SecItemDelete(baseQuery(key) as CFDictionary)
    }
}

struct SessionTokens: Codable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresIn: Int?
}

/// Stores the backend session in the Keychain (never in UserDefaults or files).
enum TokenStore {
    private static let key = "session.tokens"

    static func load() -> SessionTokens? {
        Keychain.data(for: key).flatMap { try? JSONDecoder().decode(SessionTokens.self, from: $0) }
    }

    /// Returns false if the Keychain refused to store the session.
    @discardableResult
    static func save(_ tokens: SessionTokens) -> Bool {
        guard let data = try? JSONEncoder().encode(tokens) else { return false }
        return Keychain.set(data, for: key)
    }

    static func clear() {
        Keychain.delete(key)
    }
}
