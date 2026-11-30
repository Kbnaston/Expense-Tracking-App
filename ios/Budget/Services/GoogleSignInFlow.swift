import UIKit
#if canImport(GoogleSignIn)
import GoogleSignIn
#endif

enum GoogleSignInFlowError: LocalizedError {
    case notConfigured
    case unavailable
    case cancelled
    case failed

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Sign in with Google isn't set up in this build yet. Add your Google client ID (GOOGLE_CLIENT_ID)."
        case .unavailable: "Sign in with Google isn't available in this build."
        case .cancelled: "Google sign-in was cancelled."
        case .failed: "Google sign-in couldn't be completed. Please try again."
        }
    }
}

/// Shows Google's own sign-in screen and returns a Google ID token, which the
/// server verifies. Your Google password never touches this app or our server.
@MainActor
enum GoogleSignInFlow {
    /// The iOS OAuth client ID, injected into Info.plist from the GOOGLE_CLIENT_ID build setting.
    static var clientID: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String,
              !raw.isEmpty, !raw.contains("$(") else { return nil }
        return raw
    }

    static var isConfigured: Bool {
        #if canImport(GoogleSignIn)
        clientID != nil
        #else
        false
        #endif
    }

    static func idToken() async throws -> String {
        #if canImport(GoogleSignIn)
        guard let clientID else { throw GoogleSignInFlowError.notConfigured }
        guard let presenter = topViewController() else { throw GoogleSignInFlowError.failed }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            guard let token = result.user.idToken?.tokenString else { throw GoogleSignInFlowError.failed }
            // Our server issues its own session, so don't keep a Google session on the device.
            GIDSignIn.sharedInstance.signOut()
            return token
        } catch let error as GoogleSignInFlowError {
            throw error
        } catch let error as NSError where error.domain == kGIDSignInErrorDomain
                                       && error.code == GIDSignInError.Code.canceled.rawValue {
            throw GoogleSignInFlowError.cancelled
        } catch {
            throw GoogleSignInFlowError.failed
        }
        #else
        throw GoogleSignInFlowError.unavailable
        #endif
    }

    /// Passes the redirect back from Google's sign-in page to the SDK.
    @discardableResult
    static func handle(_ url: URL) -> Bool {
        #if canImport(GoogleSignIn)
        GIDSignIn.sharedInstance.handle(url)
        #else
        false
        #endif
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
