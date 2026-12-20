import CryptoKit
import Foundation
import Security

/// Hard link between Quantivita and Progressa (docs/progressa-integration.md §10.8): both apps
/// sign in to the same Supabase user. The server says whether this is switched on, so the
/// app keeps working exactly as before until the server is configured for it.
struct SharedSignInConfig: Decodable, Equatable {
    let enabled: Bool
    let supabaseUrl: String?
    let supabaseAnonKey: String?

    var endpoint: (url: URL, anonKey: String)? {
        guard enabled, let supabaseUrl, let url = URL(string: supabaseUrl),
              let supabaseAnonKey, !supabaseAnonKey.isEmpty else { return nil }
        return (url, supabaseAnonKey)
    }
}

struct SharedSession: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let userId: String
    let expiresAt: Date

    var needsRefresh: Bool { expiresAt.timeIntervalSinceNow < 60 }

    /// Supabase Auth token response (`/auth/v1/token`).
    static func decode(_ data: Data, now: Date = Date()) throws -> SharedSession {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = object["access_token"] as? String, !accessToken.isEmpty,
              let refreshToken = object["refresh_token"] as? String, !refreshToken.isEmpty,
              let user = object["user"] as? [String: Any], let userId = user["id"] as? String else {
            throw SharedAccountError.invalidResponse
        }
        let expiresIn = (object["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return SharedSession(accessToken: accessToken, refreshToken: refreshToken, userId: userId,
                             expiresAt: now.addingTimeInterval(expiresIn))
    }
}

enum SharedAccountError: LocalizedError {
    case disabled
    case missingAppleToken
    case invalidResponse
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .disabled: return "Shared sign-in is not available yet."
        case .missingAppleToken: return "Apple did not return a sign-in token. Please try again."
        case .invalidResponse: return "The sign-in service returned an invalid response."
        case let .rejected(message): return message
        }
    }
}

enum AppleNonce {
    static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Apple gets the hash, Supabase gets the raw nonce and checks they match.
    static func sha256(_ nonce: String) -> String {
        SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

final class SharedAccountService {
    private let urlSession: URLSession
    private let store: AccountDataStore

    init(urlSession: URLSession = .shared,
         store: AccountDataStore = KeychainAccountDataStore(key: "shared-session")) {
        self.urlSession = urlSession
        self.store = store
    }

    func signInWithApple(idToken: String, nonce: String, config: SharedSignInConfig) async throws -> SharedSession {
        try await token(grant: "id_token", body: ["provider": "apple", "id_token": idToken, "nonce": nonce], config: config)
    }

    func signInWithPassword(email: String, password: String, config: SharedSignInConfig) async throws -> SharedSession {
        try await token(grant: "password", body: [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password,
        ], config: config)
    }

    func validSession(config: SharedSignInConfig) async throws -> SharedSession? {
        guard let session = try loadSession() else { return nil }
        guard session.needsRefresh else { return session }
        let refreshed = try await token(grant: "refresh_token", body: ["refresh_token": session.refreshToken], config: config)
        try save(refreshed)
        return refreshed
    }

    func loadSession() throws -> SharedSession? {
        guard let data = try store.load() else { return nil }
        return try? JSONDecoder().decode(SharedSession.self, from: data)
    }

    func save(_ session: SharedSession) throws { try store.save(JSONEncoder().encode(session)) }

    func clear() { try? store.delete() }

    private func token(grant: String, body: [String: String], config: SharedSignInConfig) async throws -> SharedSession {
        guard let endpoint = config.endpoint else { throw SharedAccountError.disabled }
        var components = URLComponents(url: endpoint.url.appendingPathComponent("auth/v1/token"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "grant_type", value: grant)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue(endpoint.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SharedAccountError.invalidResponse }
        guard 200..<300 ~= http.statusCode else {
            if grant == "password", http.statusCode == 400 {
                throw SharedAccountError.rejected("That email and password don't match a Progressa account.")
            }
            throw SharedAccountError.rejected("Sign-in failed (\(http.statusCode)). Please try again.")
        }
        return try SharedSession.decode(data)
    }
}

struct SharedIdentityResponse: Decodable {
    let userId: String?
    let canMergeIntoExistingAccount: Bool?
}
