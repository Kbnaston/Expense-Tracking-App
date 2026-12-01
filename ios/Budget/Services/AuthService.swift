import Foundation
import Observation

struct UserProfile: Codable, Equatable {
    let id: String
    let email: String
    let mfaEnabled: Bool
    /// False for accounts created with Sign in with Google (they have no password).
    let hasPassword: Bool?
    let googleLinked: Bool?
    let createdAt: String

    var usesPassword: Bool { hasPassword ?? true }
}

/// How the user proves it's them before a sensitive action.
enum IdentityProof {
    case password(String)
    case google
}

struct TwoFactorSetup: Decodable {
    let secret: String
    let otpauthUrl: String
}

enum LoginOutcome {
    case signedIn
    case needsSecondFactor(mfaToken: String)
}

/// The optional online account (sign-in, Google, two-factor). Everything in the app
/// works offline without an account.
@Observable
@MainActor
final class AuthService {
    static let shared = AuthService()

    /// Online accounts are switched off for now, so Pebble runs entirely on this iPhone.
    /// Sign-in, two-factor and saving data to an account live on the feature/account-sync branch.
    /// Turn this on (and point APIBaseURL at a running server) to bring them back.
    static let accountsEnabled = false

    private(set) var isSignedIn: Bool
    private(set) var profile: UserProfile?

    private let api = APIClient.shared
    @ObservationIgnored private var expiryObserver: NSObjectProtocol?

    private struct Credentials: Encodable { let email: String; let password: String }
    private struct AuthResponse: Decodable { let mfaRequired: Bool; let mfaToken: String?; let tokens: SessionTokens? }
    private struct RecoveryCodes: Decodable { let recoveryCodes: [String] }

    init() {
        isSignedIn = Self.accountsEnabled && TokenStore.load() != nil
        expiryObserver = NotificationCenter.default.addObserver(forName: .sessionExpired, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.clearLocalSession() }
        }
    }

    var isBackendConfigured: Bool { Self.accountsEnabled && APIClient.configuredBaseURL() != nil }

    func register(email: String, password: String) async throws {
        let response: AuthResponse = try await api.request(
            "POST", "auth/register", body: Credentials(email: email, password: password), auth: false)
        try await complete(response)
    }

    func login(email: String, password: String) async throws -> LoginOutcome {
        let response: AuthResponse = try await api.request(
            "POST", "auth/login", body: Credentials(email: email, password: password), auth: false)
        if response.mfaRequired, let token = response.mfaToken { return .needsSecondFactor(mfaToken: token) }
        try await complete(response)
        return .signedIn
    }

    /// Sign in with Google: creates the account on first use, or links an existing
    /// account with the same email. Two-factor still applies if it's turned on.
    func signInWithGoogle() async throws -> LoginOutcome {
        guard isBackendConfigured else { throw APIError.notConfigured }
        let idToken = try await GoogleSignInFlow.idToken()
        let response: AuthResponse = try await api.request(
            "POST", "auth/google", body: ["idToken": idToken], auth: false)
        if response.mfaRequired, let token = response.mfaToken { return .needsSecondFactor(mfaToken: token) }
        try await complete(response)
        return .signedIn
    }

    /// Builds the request body proving identity: a password, or a fresh Google sign-in.
    private func proofBody(_ proof: IdentityProof, extra: [String: String] = [:]) async throws -> [String: String] {
        var body = extra
        switch proof {
        case .password(let password): body["password"] = password
        case .google: body["googleIdToken"] = try await GoogleSignInFlow.idToken()
        }
        return body
    }

    func verifySecondFactor(mfaToken: String, code: String) async throws {
        let response: AuthResponse = try await api.request(
            "POST", "auth/mfa/verify", body: ["mfaToken": mfaToken, "code": code], auth: false)
        try await complete(response)
    }

    private func complete(_ response: AuthResponse) async throws {
        guard let tokens = response.tokens else { throw APIError.invalidResponse }
        // Don't show as signed in if the session couldn't be stored securely.
        guard TokenStore.save(tokens) else { throw APIError.sessionNotSaved }
        isSignedIn = true
        await refreshProfile()
    }

    func refreshProfile() async {
        guard isSignedIn else { return }
        profile = try? await api.request("GET", "me")
    }

    func signOut() async {
        if let tokens = TokenStore.load() {
            try? await api.send("POST", "auth/logout", body: ["refreshToken": tokens.refreshToken], auth: false)
        }
        clearLocalSession()
    }

    /// Signs out every device signed in to this account.
    func signOutEverywhere() async throws {
        try await api.send("POST", "auth/logout-all")
        clearLocalSession()
    }

    func clearLocalSession() {
        TokenStore.clear()
        isSignedIn = false
        profile = nil
    }

    // MARK: Two-factor

    func beginTwoFactorSetup() async throws -> TwoFactorSetup {
        try await api.request("POST", "auth/mfa/setup")
    }

    /// Returns one-time recovery codes the user must save.
    func enableTwoFactor(code: String) async throws -> [String] {
        let response: RecoveryCodes = try await api.request("POST", "auth/mfa/enable", body: ["code": code])
        await refreshProfile()
        return response.recoveryCodes
    }

    func disableTwoFactor(proof: IdentityProof, code: String) async throws {
        try await api.send("POST", "auth/mfa/disable", body: try await proofBody(proof, extra: ["code": code]))
        await refreshProfile()
    }

    // MARK: Data rights

    func exportServerData() async throws -> Data {
        try await api.data("GET", "me/export")
    }

    /// Permanently deletes the cloud account and revokes every bank connection.
    func deleteAccount(proof: IdentityProof) async throws {
        try await api.send("DELETE", "me", body: try await proofBody(proof))
        clearLocalSession()
    }
}
