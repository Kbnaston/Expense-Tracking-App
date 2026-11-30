import UIKit
#if canImport(LinkKit)
import LinkKit
#endif

struct PlaidLinkSuccess {
    let publicToken: String
    let institutionId: String?
    let institutionName: String?
}

enum PlaidLinkError: LocalizedError {
    case unavailable
    case cancelled
    case failed

    var errorDescription: String? {
        switch self {
        case .unavailable: "Bank linking isn't available in this build."
        case .cancelled: "Bank connection cancelled."
        case .failed: "The bank connection couldn't be completed. Please try again."
        }
    }
}

/// Presents Plaid Link, Plaid's secure UI where the user signs in to their bank.
/// Bank credentials go straight to Plaid; this app and its server never see them.
@MainActor
enum PlaidLinkFlow {
    static var isAvailable: Bool {
        #if canImport(LinkKit)
        true
        #else
        false
        #endif
    }

    #if canImport(LinkKit)
    private static var handler: Handler?

    private final class ResumeOnce {
        private var continuation: CheckedContinuation<PlaidLinkSuccess, Error>?
        init(_ continuation: CheckedContinuation<PlaidLinkSuccess, Error>) { self.continuation = continuation }
        func resume(_ result: Result<PlaidLinkSuccess, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }
    #endif

    static func open(linkToken: String) async throws -> PlaidLinkSuccess {
        #if canImport(LinkKit)
        return try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            var configuration = LinkTokenConfiguration(token: linkToken) { success in
                handler = nil
                once.resume(.success(PlaidLinkSuccess(
                    publicToken: success.publicToken,
                    institutionId: success.metadata.institution.id,
                    institutionName: success.metadata.institution.name
                )))
            }
            configuration.onExit = { exit in
                handler = nil
                once.resume(.failure(exit.error == nil ? PlaidLinkError.cancelled : PlaidLinkError.failed))
            }
            switch Plaid.create(configuration) {
            case .failure:
                once.resume(.failure(PlaidLinkError.failed))
            case .success(let created):
                guard let presenter = UIApplication.topViewController() else {
                    once.resume(.failure(PlaidLinkError.unavailable))
                    return
                }
                handler = created
                created.open(presentUsing: .viewController(presenter))
            }
        }
        #else
        throw PlaidLinkError.unavailable
        #endif
    }
}

extension UIApplication {
    static func topViewController() -> UIViewController? {
        let scene = shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
