import Foundation

/// The server's final no to a purchase; sending it again gives the same answer.
struct PurchaseRefusal: Error, Equatable {
    var code: String
    var message: String
    var isOtherUser: Bool { code == "transaction_other_user" }
}

protocol SubscriptionServing {
    func subscription(session: ProgressaSession) async throws -> ProgressaSubscription
    /// Throws `PurchaseRefusal` for a final no and any other error when it has to be tried again later.
    func present(signedTransaction: String, session: ProgressaSession) async throws -> ProgressaSubscription
}

/// Who has Progressa Pro is decided by the Quantivita server, next to the plans (TrainingPlanService).
final class SubscriptionService: SubscriptionServing {
    private let baseURL: URL
    private let urlSession: URLSession

    init(bundle: Bundle = .main, baseURL: URL? = nil, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
            ?? (bundle.object(forInfoDictionaryKey: "ProgressaPlansURL") as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://api.quantivita.bryandijkh.com")!
        self.urlSession = urlSession
    }

    func subscription(session: ProgressaSession) async throws -> ProgressaSubscription { try await send("GET", session: session) }

    func present(signedTransaction: String, session: ProgressaSession) async throws -> ProgressaSubscription {
        try await send("POST", body: JSONEncoder().encode(["signedTransaction": signedTransaction]), session: session)
    }

    private func send(_ method: String, body: Data? = nil, session: ProgressaSession) async throws -> ProgressaSubscription {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/progressa/subscription"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "authorization")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "content-type") }
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProgressaClientError.invalidResponse }
        guard http.statusCode == 200 else {
            let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = answer?["error"] as? String ?? ""
            if body != nil, http.statusCode == 400 || http.statusCode == 409 {
                throw PurchaseRefusal(code: answer?["code"] as? String ?? "", message: message.isEmpty ? "This purchase was not accepted." : message)
            }
            throw ProgressaClientError.server(http.statusCode, message)
        }
        return try TrainingAnalysisService.decoder.decode(ProgressaSubscription.self, from: data)
    }
}

/// Remembers on this phone what the server last said, per user, and who the purchases without an
/// account (made in version 1.6.2) belong to.
struct SubscriptionMemory {
    /// Stands for an account we do not know, only that it is not the one that asked.
    static let someoneElse = "other"
    static let approvalLasts: TimeInterval = 86_400

    var defaults: UserDefaults = .standard

    func last(for userId: String) -> StoredSubscription? {
        defaults.data(forKey: "progressa.pro.status.\(userId)").flatMap { try? JSONDecoder().decode(StoredSubscription.self, from: $0) }
    }
    func save(_ value: StoredSubscription, for userId: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: "progressa.pro.status.\(userId)")
    }

    func owner(of originalId: UInt64) -> String? { defaults.string(forKey: "progressa.pro.owner.\(originalId)") }
    func setOwner(_ userId: String, of originalId: UInt64) { defaults.set(userId, forKey: "progressa.pro.owner.\(originalId)") }

    /// Someone else (a parent, the bank) has to approve the purchase. A no is never reported, and
    /// Apple drops the question after a day.
    func isWaitingForApproval(_ userId: String, now: Date) -> Bool {
        guard let asked = defaults.object(forKey: "progressa.pro.asked.\(userId)") as? Date else { return false }
        return now < asked.addingTimeInterval(Self.approvalLasts)
    }
    func setAskedForApproval(_ date: Date?, by userId: String) { defaults.set(date, forKey: "progressa.pro.asked.\(userId)") }

    func forget(_ userId: String) {
        defaults.removeObject(forKey: "progressa.pro.status.\(userId)")
        defaults.removeObject(forKey: "progressa.pro.asked.\(userId)")
    }
}
