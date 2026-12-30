import Foundation

protocol TrainingAnalysisServing {
    func strengthHistory(since: Date, session: ProgressaSession) async throws -> [AnalysisWorkout]
    func progressIndex(from: String?, to: String?, session: ProgressaSession) async throws -> StrengthIndex
    func trainingProgress(session: ProgressaSession) async throws -> TrainingProgress
    func performance(session: ProgressaSession) async throws -> PerformanceData
    func matchStrava(_ workouts: [AnalysisWorkout], session: ProgressaSession) async throws -> [String: StravaPower]
}

/// Training statistics from the Quantivita server, next to the plans (TrainingPlanService). The
/// Progressa sign-in says whose they are; there is no account id to send.
final class TrainingAnalysisService: TrainingAnalysisServing {
    /// The server takes no more than this per request.
    static let maxStravaMatches = 10

    private let baseURL: URL
    private let urlSession: URLSession

    init(bundle: Bundle = .main, baseURL: URL? = nil, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
            ?? (bundle.object(forInfoDictionaryKey: "ProgressaPlansURL") as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://api.quantivita.bryandijkh.com")!
        self.urlSession = urlSession
    }

    /// Dates come as `…Z` or, straight from the database, as `….123456+00:00`.
    static let decoder: JSONDecoder = {
        let fractional = ISO8601DateFormatter(), plain = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer(), text = try container.decode(String.self)
            guard let date = fractional.date(from: text) ?? plain.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported date")
            }
            return date
        }
        return decoder
    }()

    func strengthHistory(since: Date, session: ProgressaSession) async throws -> [AnalysisWorkout] {
        let history: StrengthHistory = try await send("strength-history", query: ["from": since.ISO8601Format()], session: session)
        return history.workouts ?? []
    }

    func progressIndex(from: String?, to: String?, session: ProgressaSession) async throws -> StrengthIndex {
        try await send("progress-index", query: ["from": from, "to": to].compactMapValues { $0 }, session: session)
    }

    func trainingProgress(session: ProgressaSession) async throws -> TrainingProgress { try await send("training-progress", session: session) }

    func performance(session: ProgressaSession) async throws -> PerformanceData { try await send("performance", session: session) }

    func matchStrava(_ workouts: [AnalysisWorkout], session: ProgressaSession) async throws -> [String: StravaPower] {
        let rows = workouts.map { workout -> [String: Any] in
            ["healthKitId": workout.id, "startTime": workout.startTime.ISO8601Format(), "elapsedSeconds": workout.elapsedSeconds ?? workout.durationMinutes * 60]
        }
        let body = try JSONSerialization.data(withJSONObject: ["workouts": rows])
        let matches: StravaMatches = try await send("performance/strava", body: body, session: session)
        return matches.power
    }

    private func send<T: Decodable>(_ path: String, query: [String: String] = [:], body: Data? = nil, session: ProgressaSession) async throws -> T {
        var url = baseURL.appendingPathComponent("api/progressa/\(path)")
        if !query.isEmpty { url.append(queryItems: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        // Matching looks up every workout on Strava, so that request may take longer.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: body == nil ? 20 : 60)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "authorization")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProgressaClientError.invalidResponse }
        guard 200..<300 ~= http.statusCode else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw ProgressaClientError.server(http.statusCode, message ?? "")
        }
        return try Self.decoder.decode(T.self, from: data)
    }
}
