import Foundation

extension Notification.Name {
    /// Posted when the server rejects the refresh token (session revoked or expired).
    static let sessionExpired = Notification.Name("Budget.sessionExpired")
}

struct EmptyResponse: Decodable {}

enum APIError: LocalizedError {
    case notConfigured
    case unauthorized
    case server(status: Int, code: String, message: String)
    case offline
    case transport(URLError)
    case invalidResponse
    case sessionNotSaved

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Sign-in isn't set up in this build. Add your server address (APIBaseURL)."
        case .unauthorized: "Your session has ended. Please sign in again."
        case .server(_, _, let message): message
        case .offline: "You're offline. Check your connection and try again."
        case .transport(let error): error.localizedDescription
        case .invalidResponse: "The server sent an unexpected response."
        case .sessionNotSaved: "Your sign-in couldn't be saved securely on this device. Please try again."
        }
    }

    var code: String? {
        if case .server(_, let code, _) = self { return code }
        return nil
    }
}

/// HTTPS client for the Budget backend. Handles bearer auth and transparently
/// rotates the refresh token once when an access token expires.
actor APIClient {
    static let shared = APIClient()

    let baseURL: URL?
    private let session: URLSession
    private let decoder = JSONDecoder()
    private var refreshTask: Task<RefreshOutcome, Never>?

    private enum RefreshOutcome { case refreshed, rejected, failed }
    private struct ErrorBody: Decodable { let error: String; let message: String? }

    init(baseURL: URL? = APIClient.configuredBaseURL()) {
        self.baseURL = baseURL
        // Ephemeral: no on-disk cache or cookies for financial responses.
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        session = URLSession(configuration: config)
    }

    static func configuredBaseURL() -> URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String,
              !raw.isEmpty, !raw.contains("$("), let url = URL(string: raw) else { return nil }
        return url
    }

    func request<T: Decodable>(_ method: String, _ path: String, body: (any Encodable)? = nil, auth: Bool = true) async throws -> T {
        let data = try await perform(method, path, body: body, auth: auth, allowRefresh: true)
        if T.self == EmptyResponse.self, let empty = EmptyResponse() as? T { return empty }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }

    func send(_ method: String, _ path: String, body: (any Encodable)? = nil, auth: Bool = true) async throws {
        _ = try await perform(method, path, body: body, auth: auth, allowRefresh: true)
    }

    func data(_ method: String, _ path: String) async throws -> Data {
        try await perform(method, path, body: nil, auth: true, allowRefresh: true)
    }

    private func perform(_ method: String, _ path: String, body: (any Encodable)?, auth: Bool, allowRefresh: Bool) async throws -> Data {
        guard let baseURL else { throw APIError.notConfigured }
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if auth {
            guard let tokens = TokenStore.load() else { throw APIError.unauthorized }
            request.setValue("Bearer \(tokens.accessToken)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .notConnectedToInternet || error.code == .networkConnectionLost { throw APIError.offline }
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }

        if http.statusCode == 401, auth, allowRefresh {
            switch await refreshTokens() {
            case .refreshed:
                return try await perform(method, path, body: body, auth: auth, allowRefresh: false)
            case .rejected:
                TokenStore.clear()
                await MainActor.run { NotificationCenter.default.post(name: .sessionExpired, object: nil) }
                throw APIError.unauthorized
            case .failed:
                throw APIError.offline
            }
        }

        guard (200..<300).contains(http.statusCode) else {
            let parsed = try? decoder.decode(ErrorBody.self, from: data)
            throw APIError.server(
                status: http.statusCode,
                code: parsed?.error ?? "http_\(http.statusCode)",
                message: parsed?.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode).capitalized
            )
        }
        return data
    }

    /// Single-flight refresh: concurrent 401s share one refresh request.
    private func refreshTokens() async -> RefreshOutcome {
        if let refreshTask { return await refreshTask.value }
        let task = Task { () -> RefreshOutcome in
            guard let current = TokenStore.load() else { return .rejected }
            do {
                let fresh: SessionTokens = try await self.request(
                    "POST", "auth/refresh", body: ["refreshToken": current.refreshToken], auth: false)
                TokenStore.save(fresh)
                return .refreshed
            } catch let error as APIError {
                if case .server(let status, _, _) = error, status == 401 { return .rejected }
                return .failed
            } catch {
                return .failed
            }
        }
        refreshTask = task
        let outcome = await task.value
        refreshTask = nil
        return outcome
    }
}
