import Foundation

struct StravaStatus: Decodable, Equatable {
    /// Strava lets only a few people connect until it has approved Progressa. Without this nothing of Strava is shown.
    var available: Bool
    var connected: Bool
    /// The connection is the one the user made in Quantivita.
    var viaQuantivita: Bool
    /// Workout id to the number of the activity on Strava.
    var shared: [String: String]
}

struct StravaShareRequest: Codable, Equatable {
    var workoutId: String
    var title: String
    var usesPounds: Bool
    var utcOffset: Int
    var calories: Double?
    /// Seconds since the start, and beats per minute.
    var heartRate: [[Int]]
    /// Only add to an activity Strava has. Strava takes recordings of Apple's Workout app by itself.
    var onlyExisting = true
}

struct StravaShareResult: Decodable, Equatable {
    enum Kind: String, Decodable { case created, added, updated, processing, waiting }
    var activityId: String?
    var result: Kind
}

protocol StravaServing {
    func status(session: ProgressaSession) async throws -> StravaStatus
    func authorizeURL(state: String, session: ProgressaSession) async throws -> URL
    func exchange(code: String, scope: String, session: ProgressaSession) async throws -> StravaStatus
    func disconnect(session: ProgressaSession) async throws -> StravaStatus
    func share(_ request: StravaShareRequest, session: ProgressaSession) async throws -> StravaShareResult
}

/// Strava through the Quantivita server, which keeps the keys and reads the sets itself.
final class StravaService: StravaServing {
    private let baseURL: URL
    private let urlSession: URLSession

    init(bundle: Bundle = .main, baseURL: URL? = nil, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
            ?? (bundle.object(forInfoDictionaryKey: "ProgressaPlansURL") as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://api.quantivita.bryandijkh.com")!
        self.urlSession = urlSession
    }

    func status(session: ProgressaSession) async throws -> StravaStatus { try await send("GET", "", session: session) }

    func authorizeURL(state: String, session: ProgressaSession) async throws -> URL {
        struct Answer: Decodable { let url: URL }
        let answer: Answer = try await send("POST", "/authorize", body: ["state": state], session: session)
        return answer.url
    }

    func exchange(code: String, scope: String, session: ProgressaSession) async throws -> StravaStatus {
        try await send("POST", "/exchange", body: ["code": code, "scope": scope], session: session)
    }

    func disconnect(session: ProgressaSession) async throws -> StravaStatus { try await send("DELETE", "", session: session) }

    /// The server waits for Strava to process the workout, usually two seconds.
    func share(_ request: StravaShareRequest, session: ProgressaSession) async throws -> StravaShareResult {
        try await send("POST", "/share", body: request, timeout: 75, session: session)
    }

    private struct Failure: Decodable { let error: String?; let code: String? }

    private func send<T: Decodable>(_ method: String, _ path: String, body: (any Encodable)? = nil, timeout: TimeInterval = 20, session: ProgressaSession) async throws -> T {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/progressa/strava\(path)"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProgressaClientError.invalidResponse }
        guard 200..<300 ~= http.statusCode else {
            let failure = try? JSONDecoder().decode(Failure.self, from: data)
            if failure?.code == "strava_not_connected" { throw StravaError.notConnected }
            if let message = failure?.error, http.statusCode != 401 { throw StravaError.refused(message) }
            throw ProgressaClientError.server(http.statusCode, failure?.error ?? "")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

enum StravaError: LocalizedError, Equatable {
    case notConnected
    case refused(String)
    case unexpected

    var errorDescription: String? {
        switch self {
        case .notConnected: return "Connect Strava again to share this workout."
        case .refused(let message): return message
        case .unexpected: return "Strava did not answer as expected. Try again."
        }
    }
}
