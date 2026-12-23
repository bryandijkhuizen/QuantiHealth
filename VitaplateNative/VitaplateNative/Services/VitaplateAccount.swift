import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security

/// Which account this iPhone is connected to, and the proof of it.
struct AccountSession: Codable, Equatable, Sendable {
    var accountId: String
    var token: String
}

enum AccountError: Error, Equatable {
    case noConnection
    /// The server no longer knows this iPhone: the account was disconnected elsewhere.
    case signedOut
    case server(Int)
}

/// The Quantivita server, as far as Vitaplate uses it. Behind a protocol so tests and
/// example data never reach the network.
protocol VitaplateServing: Sendable {
    func signIn(identityToken: String, nonce: String) async throws -> AccountSession
    /// The plan proposal that waits for an answer, if any.
    func proposal(_ session: AccountSession) async throws -> PlanProposal?
    func send(plan: RemotePlan?, floor: Double?, _ session: AccountSession) async throws
    func send(days: [SyncDay], _ session: AccountSession) async throws
    func answer(_ proposalID: String, accept: Bool, _ session: AccountSession) async throws
    /// Sends the facts typed here and returns the shared profile as it is after that.
    func profile(sending fields: [String: OutgoingField], _ session: AccountSession) async throws -> RemoteProfile
    /// Removes what Vitaplate keeps on the server and signs it out everywhere.
    func disconnect(_ session: AccountSession) async throws
    /// The open connection: first `LiveRule.connected`, then what changed, as the server names it.
    func events(_ session: AccountSession) -> AsyncThrowingStream<String, Error>
}

/// Where the session is kept. The real one is the keychain.
protocol SessionStoring: Sendable {
    func load() -> AccountSession?
    func save(_ session: AccountSession)
    func delete()
}

struct KeychainSessionStore: SessionStoring {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.bryandijkh.vitaplate.account",
         kSecAttrAccount as String: "session"]
    }

    func load() -> AccountSession? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(AccountSession.self, from: data)
    }

    func save(_ session: AccountSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}

struct VitaplateServer: VitaplateServing {
    static let app = "vitaplate"

    /// For testing, start with `-VitaplateAPIBaseURL https://…`. A released app always uses production.
    static let baseURL: URL = {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: "VitaplateAPIBaseURL"), let url = URL(string: text) { return url }
        #endif
        return URL(string: "https://api.quantivita.bryandijkh.com")!
    }()

    private struct SignIn: Encodable { let app: String; let identityToken: String; let nonce: String }
    private struct PlanBody: Encodable { let plan: RemotePlan?; let floorKcal: Double? }
    private struct DaysBody: Encodable { let days: [SyncDay] }
    private struct State: Decodable { let proposal: PlanProposal? }
    private struct Nothing: Encodable {}
    private struct ProfileBody: Encodable { let fields: [String: OutgoingField] }

    /// The shared profile as the server writes it: numbers or text per fact, times with milliseconds.
    private struct ProfileAnswer: Decodable {
        struct Field: Decodable {
            let value: String?
            let updatedAt: String
            let by: String?
            let measuredAt: String?

            enum CodingKeys: String, CodingKey { case value, updatedAt, by, measuredAt }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let number = try? container.decode(Double.self, forKey: .value) { value = String(number) }
                else { value = try? container.decode(String.self, forKey: .value) }
                updatedAt = try container.decode(String.self, forKey: .updatedAt)
                by = try? container.decode(String.self, forKey: .by)
                measuredAt = try? container.decode(String.self, forKey: .measuredAt)
            }
        }

        struct Quantivita: Decodable {
            let weightKg: Double?
            let weightMeasuredAt: String?
            let heightCm: Double?
            let birthYear: Int?
            let biologicalSex: String?

            enum CodingKeys: String, CodingKey { case weightKg, weightMeasuredAt, heightCm, birthYear, biologicalSex }

            // Each part on its own: one value in an unexpected shape must not lose the rest.
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                weightKg = try? container.decode(Double.self, forKey: .weightKg)
                weightMeasuredAt = try? container.decode(String.self, forKey: .weightMeasuredAt)
                heightCm = try? container.decode(Double.self, forKey: .heightCm)
                birthYear = (try? container.decode(Double.self, forKey: .birthYear)).map { Int($0) }
                biologicalSex = try? container.decode(String.self, forKey: .biologicalSex)
            }
        }

        let fields: [String: Field]?
        let quantivita: Quantivita?

        enum CodingKeys: String, CodingKey { case fields, quantivita }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            fields = try? container.decode([String: Field].self, forKey: .fields)
            quantivita = try? container.decode(Quantivita.self, forKey: .quantivita)
        }

        var profile: RemoteProfile {
            var result = RemoteProfile()
            for (name, field) in fields ?? [:] {
                guard let updatedAt = VitaplateServer.date(field.updatedAt) else { continue }
                result.fields[name] = RemoteField(
                    value: field.value, updatedAt: updatedAt, by: field.by ?? "", measuredAt: field.measuredAt.flatMap(VitaplateServer.date)
                )
            }
            result.quantivitaWeightKg = quantivita?.weightKg
            result.quantivitaWeightDate = quantivita?.weightMeasuredAt.flatMap(VitaplateServer.date)
            result.quantivitaHeightCm = quantivita?.heightCm
            result.quantivitaBirthYear = quantivita?.birthYear
            result.quantivitaSex = quantivita?.biologicalSex
            return result
        }
    }

    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }

    /// Reads the answer of the shared profile. Internal so a test can check it against the server's shape.
    static func remoteProfile(from data: Data) throws -> RemoteProfile {
        try JSONDecoder().decode(ProfileAnswer.self, from: data).profile
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    func signIn(identityToken: String, nonce: String) async throws -> AccountSession {
        let body = SignIn(app: Self.app, identityToken: identityToken, nonce: nonce)
        return try JSONDecoder().decode(AccountSession.self, from: try await send("POST", "/api/auth/apple/app-session", body: body, session: nil))
    }

    func proposal(_ session: AccountSession) async throws -> PlanProposal? {
        try JSONDecoder().decode(State.self, from: try await send("GET", "/vitaplate/nutrition", body: Nothing?.none, session: session)).proposal
    }

    func send(plan: RemotePlan?, floor: Double?, _ session: AccountSession) async throws {
        _ = try await send("PUT", "/vitaplate/nutrition/plan", body: PlanBody(plan: plan, floorKcal: floor), session: session)
    }

    func send(days: [SyncDay], _ session: AccountSession) async throws {
        _ = try await send("PUT", "/vitaplate/nutrition/days", body: DaysBody(days: days), session: session)
    }

    func answer(_ proposalID: String, accept: Bool, _ session: AccountSession) async throws {
        let id = proposalID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? proposalID
        _ = try await send("POST", "/vitaplate/nutrition/proposals/\(id)/\(accept ? "accept" : "dismiss")", body: Nothing(), session: session)
    }

    func profile(sending fields: [String: OutgoingField], _ session: AccountSession) async throws -> RemoteProfile {
        let data = fields.isEmpty
            ? try await send("GET", "/vita/profile", body: Nothing?.none, session: session)
            : try await send("PUT", "/vita/profile", body: ProfileBody(fields: fields), session: session)
        return try Self.remoteProfile(from: data)
    }

    func disconnect(_ session: AccountSession) async throws {
        _ = try await send("DELETE", "/vita/apps/\(Self.app)", body: Nothing?.none, session: session)
    }

    func events(_ session: AccountSession) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = URL(string: Self.baseURL.absoluteString + "/api/users/\(session.accountId)/vita/events") else { throw AccountError.server(0) }
                    var request = URLRequest(url: url)
                    request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    // The server sends a line every 25 seconds; a longer silence means the connection is gone.
                    request.timeoutInterval = 70
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if status == 401 { throw AccountError.signedOut }
                    guard status == 200 else { throw AccountError.server(status) }
                    continuation.yield(LiveRule.connected)
                    for try await line in bytes.lines {
                        if let event = LiveRule.event(in: line) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func send<Body: Encodable>(_ method: String, _ path: String, body: Body?, session: AccountSession?) async throws -> Data {
        let prefix = session.map { "/api/users/\($0.accountId)" } ?? ""
        guard let url = URL(string: Self.baseURL.absoluteString + prefix + path) else { throw AccountError.server(0) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        if let session { request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.encoder.encode(body)
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw AccountError.noConnection }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, session != nil { throw AccountError.signedOut }
        guard 200..<300 ~= status else { throw AccountError.server(status) }
        return data
    }
}

/// The optional account: signing in with Apple, sending the plan and the logged days, and
/// the plan proposal an assistant left. Without an account nothing here does anything.
@MainActor
@Observable
final class VitaplateAccount {
    private(set) var session: AccountSession?
    private(set) var proposal: PlanProposal?
    /// Why the last sign-in or sync did not work, in words for the person.
    private(set) var problem: String?
    private(set) var isBusy = false
    private(set) var lastSync: Date?
    /// The shared Vita profile as last read, for filling in About you the first time.
    private(set) var shared: RemoteProfile?
    /// Go up when the server says something changed; the sync view runs again when they do.
    private(set) var foodTick = 0
    private(set) var profileTick = 0

    var isConnected: Bool { session != nil }

    private let server: any VitaplateServing
    private let store: any SessionStoring
    private let defaults: UserDefaults
    private var nonce = ""
    private var isSyncing = false
    private var isSharing = false
    private var syncAgain = false
    private var shareAgain = false

    private static let sentDaysKey = "VPSentDays"
    private static let sentPlanKey = "VPSentPlan"
    private static let lastSyncKey = "VPLastSync"

    init(server: any VitaplateServing = VitaplateServer(), store: any SessionStoring = KeychainSessionStore(), defaults: UserDefaults = .standard) {
        self.server = server
        self.store = store
        self.defaults = defaults
        session = store.load()
        lastSync = defaults.object(forKey: Self.lastSyncKey) as? Date
    }

    // MARK: Sign in with Apple

    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        nonce = bytes.map { String(format: "%02x", $0) }.joined()
        // Vitaplate asks for nothing: no name, no email address.
        request.requestedScopes = []
        // Apple gets the hash, the server gets the number itself and checks they belong together.
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func finish(_ result: Result<ASAuthorization, Error>) async {
        problem = nil
        switch result {
        case let .failure(error):
            if (error as? ASAuthorizationError)?.code != .canceled { problem = String(localized: "Signing in did not work. Try again.") }
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
                problem = String(localized: "Signing in did not work. Try again.")
                return
            }
            await signIn(identityToken: token)
        }
    }

    func signIn(identityToken: String) async {
        problem = nil
        isBusy = true
        defer { isBusy = false }
        do {
            let new = try await server.signIn(identityToken: identityToken, nonce: nonce)
            store.save(new)
            forgetWhatWasSent()
            session = new
        } catch {
            problem = Self.text(for: error)
        }
    }

    /// Removes Vitaplate's data from the server. What is on this iPhone stays.
    func disconnect() async {
        guard let session else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await server.disconnect(session)
        } catch AccountError.signedOut {
            // Already disconnected elsewhere; nothing is left to remove.
        } catch {
            problem = Self.text(for: error)
            return
        }
        forgetSession()
    }

    // MARK: Sync

    /// Sends what changed and looks for a proposal. Safe to call often.
    func sync(days: [String: [SyncEntry]], plan: RemotePlan?, floor: Double?) async {
        guard let session else { return }
        // A request that arrives during a sync is not dropped: one more round follows it.
        guard !isSyncing else { syncAgain = true; return }
        isSyncing = true
        defer {
            isSyncing = false
            if syncAgain { syncAgain = false; foodTick += 1 }
        }
        do {
            let planMark = "\(String(describing: plan))|\(floor ?? 0)"
            if defaults.string(forKey: Self.sentPlanKey) != planMark {
                try await server.send(plan: plan, floor: floor, session)
                defaults.set(planMark, forKey: Self.sentPlanKey)
            }
            var sent = defaults.dictionary(forKey: Self.sentDaysKey) as? [String: String] ?? [:]
            // A backlog goes in a few parts; the rest follows on the next sync.
            for _ in 0..<5 {
                let part = SyncRule.daysToSend(days, sent: sent)
                if part.isEmpty { break }
                try await server.send(days: part, session)
                sent = SyncRule.afterSending(part, sent: sent)
                defaults.set(sent, forKey: Self.sentDaysKey)
            }
            proposal = try await server.proposal(session)
            problem = nil
            lastSync = .now
            defaults.set(lastSync, forKey: Self.lastSyncKey)
        } catch AccountError.signedOut {
            forgetSession()
            problem = String(localized: "This iPhone is no longer connected. Connect again to sync.")
        } catch {
            problem = Self.text(for: error)
        }
    }

    /// Sends the facts typed here to the shared Vita profile and reads it back. Returns the
    /// profile with what is newer elsewhere, or nil when nothing changes here.
    func share(_ profile: ShareableProfile?, year: Int) async -> ShareableProfile? {
        guard let session else { return nil }
        guard !isSharing else { shareAgain = true; return nil }
        isSharing = true
        defer {
            isSharing = false
            if shareAgain { shareAgain = false; profileTick += 1 }
        }
        // A failure here is not shown on its own: `sync` runs alongside and reports the connection.
        guard let remote = try? await server.profile(sending: profile.map(ProfileShareRule.outgoing) ?? [:], session) else { return nil }
        shared = remote
        guard let profile else { return nil }
        let next = ProfileShareRule.adopting(remote, into: profile, year: year)
        return next == profile ? nil : next
    }

    // MARK: Live

    /// Keeps the connection with the server open and asks for a sync as soon as it reports a
    /// change. Runs until the task is cancelled or this iPhone is no longer connected.
    func listen(retryDelay: @Sendable (Int) -> Double = LiveRule.retryDelay) async {
        var failures = 0
        while !Task.isCancelled, let session {
            do {
                for try await event in server.events(session) {
                    let parts = LiveRule.parts(for: event, reconnected: failures > 0)
                    if event == LiveRule.connected { failures = 0 }
                    if parts.contains(.food) { foodTick += 1 }
                    if parts.contains(.profile) { profileTick += 1 }
                }
            } catch AccountError.signedOut {
                // The ordinary sync finds the same and clears the account.
                foodTick += 1
                return
            } catch {}
            if Task.isCancelled { return }
            failures += 1
            try? await Task.sleep(for: .seconds(retryDelay(failures)))
        }
    }

    /// Tells the server the answer. Accepting changes the plan on this iPhone first; see `SyncRule.accepting`.
    func answer(_ proposal: PlanProposal, accept: Bool) async -> Bool {
        guard let session else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            try await server.answer(proposal.id, accept: accept, session)
            if self.proposal?.id == proposal.id { self.proposal = nil }
            return true
        } catch AccountError.server(404), AccountError.server(409) {
            // Answered already, or replaced by a newer one.
            self.proposal = nil
            return false
        } catch {
            problem = Self.text(for: error)
            return false
        }
    }

    private func forgetSession() {
        store.delete()
        session = nil
        proposal = nil
        shared = nil
        lastSync = nil
        forgetWhatWasSent()
        defaults.removeObject(forKey: Self.lastSyncKey)
    }

    /// After this everything is sent again, which is right for a new or another account.
    private func forgetWhatWasSent() {
        defaults.removeObject(forKey: Self.sentDaysKey)
        defaults.removeObject(forKey: Self.sentPlanKey)
    }

    private static func text(for error: Error) -> String {
        switch error as? AccountError {
        case .noConnection: String(localized: "No connection. Vitaplate tries again later.")
        case .signedOut: String(localized: "This iPhone is no longer connected. Connect again to sync.")
        default: String(localized: "The server did not answer as expected. Vitaplate tries again later.")
        }
    }
}

extension SyncEntry {
    init(_ entry: LogEntry) {
        self.init(
            id: entry.id.uuidString.lowercased(), meal: entry.mealRaw, name: entry.name, amount: entry.amount, unit: entry.unitRaw,
            kcal: entry.kcal, protein: entry.protein, carbs: entry.carbs, fat: entry.fat,
            saturatedFat: entry.saturatedFat, fibre: entry.fibre, salt: entry.salt, loggedAt: entry.createdAt
        )
    }
}
