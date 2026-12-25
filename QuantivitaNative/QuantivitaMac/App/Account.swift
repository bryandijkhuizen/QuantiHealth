import CryptoKit
import Foundation
import Security

/// Who is signed in on this Mac. The token can only read the dashboard.
struct MacSession: Codable, Equatable {
    var accountId: String
    var token: String
}

/// Keeps the session in the Keychain, never in a file or in the logs.
struct SessionKeychain {
    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.bryandijkh.quantivita.mac.session",
        kSecAttrAccount as String: "session",
        // The app's own keychain: no password prompt, and no other app can read it.
        kSecUseDataProtectionKeychain as String: true,
    ]

    func load() -> MacSession? {
        var item = query
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(MacSession.self, from: data)
    }

    func save(_ session: MacSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}

enum ServerError: LocalizedError {
    case notSignedIn, refused, unreachable, unexpected(Int)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: "Apple did not confirm this sign-in."
        case .refused: "This Mac is no longer signed in."
        case .unreachable: "The server could not be reached."
        case .unexpected(let status): "The server answered with an error (\(status))."
        }
    }
}

/// The Quantivita server, as far as the Mac may use it: sign in, read the dashboard, listen.
struct ServerClient {
    /// For testing, start with `-QuantivitaAPIBaseURL http://…`. A released app always uses production.
    static let baseURL: URL = {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: "QuantivitaAPIBaseURL"), let url = URL(string: text) { return url }
        #endif
        return URL(string: "https://api.quantivita.bryandijkh.com")!
    }()

    var session: URLSession = .shared

    struct SignedIn: Decodable {
        var accountId: String
        var token: String
        var hasQuantivita: Bool
    }

    static func randomNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func request(_ path: String, token: String? = nil, query: [URLQueryItem] = []) -> URLRequest {
        var components = URLComponents(url: Self.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ServerError.unreachable
        }
    }

    /// Trades Apple's identity token for a read-only token.
    func signIn(identityToken: String, nonce: String) async throws -> SignedIn {
        var request = request("api/auth/apple/app-session")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["app": "mac", "identityToken": identityToken, "nonce": nonce])
        let (data, status) = try await send(request)
        guard status == 200 else { throw status == 401 ? ServerError.notSignedIn : ServerError.unexpected(status) }
        return try JSONDecoder().decode(SignedIn.self, from: data)
    }

    /// The dashboard, or nil when the Mac already holds this revision.
    func dashboard(_ account: MacSession, revision: String?) async throws -> Data? {
        var request = request("api/users/\(account.accountId)/mac/dashboard", token: account.token,
                              query: revision.map { [URLQueryItem(name: "revision", value: $0)] } ?? [])
        request.timeoutInterval = 30
        let (data, status) = try await send(request)
        switch status {
        case 200: return data
        case 304: return nil
        case 401: throw ServerError.refused
        default: throw ServerError.unexpected(status)
        }
    }

    /// The workout in progress, if any.
    func live(_ account: MacSession) async throws -> Data {
        var request = request("api/users/\(account.accountId)/mac/live", token: account.token)
        request.timeoutInterval = 10
        let (data, status) = try await send(request)
        guard status == 200 else { throw status == 401 ? ServerError.refused : ServerError.unexpected(status) }
        return data
    }

    /// Every body measurement of the account.
    func bodyMeasurements(_ account: MacSession) async throws -> Data {
        var request = request("api/users/\(account.accountId)/mac/body-measurements", token: account.token)
        request.timeoutInterval = 30
        let (data, status) = try await send(request)
        guard status == 200 else { throw status == 401 ? ServerError.refused : ServerError.unexpected(status) }
        return data
    }

    /// Heart rate and route of one workout.
    func workoutDetail(_ account: MacSession, id: String) async throws -> Data {
        var request = request("api/users/\(account.accountId)/mac/workouts/\(id)", token: account.token)
        request.timeoutInterval = 30
        let (data, status) = try await send(request)
        guard status == 200 else { throw status == 401 ? ServerError.refused : ServerError.unexpected(status) }
        return data
    }

    /// Stays open and calls `changed` each time the server says something changed.
    /// Returns when the connection ends; the caller connects again.
    func listen(_ account: MacSession, connected: @escaping @Sendable () async -> Void, changed: @escaping @Sendable (String) async -> Void) async throws {
        var request = request("api/users/\(account.accountId)/mac/events", token: account.token)
        // The server writes a line every 25 seconds; a minute of silence means the connection is gone.
        request.timeoutInterval = 60
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw status == 401 ? ServerError.refused : ServerError.unexpected(status) }
        await connected()
        for try await line in bytes.lines where line.hasPrefix("data:") {
            await changed(line.dropFirst(5).trimmingCharacters(in: .whitespaces))
        }
    }

    func signOut(_ account: MacSession) async {
        var request = request("api/users/\(account.accountId)/vita/sign-out", token: account.token)
        request.httpMethod = "POST"
        _ = try? await send(request)
    }
}
