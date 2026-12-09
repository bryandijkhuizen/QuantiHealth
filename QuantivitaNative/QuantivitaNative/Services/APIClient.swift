import Foundation

enum APIError: LocalizedError {
    case invalidResponse
    case payloadTooLarge
    case server(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "The server returned an invalid response."
        case .payloadTooLarge: return "One Health export exceeds the upload limit. No data was removed; try a smaller date range."
        case let .server(code, message): return "Server error \(code): \(message)"
        }
    }

    var statusCode: Int? { if case let .server(code, _) = self { return code }; return nil }
}

final class APIClient {
    static let defaultBaseURL = URL(string: "https://api.quantivita.bryandijkh.com")!
    private let baseURL: URL
    private let session: URLSession
    private let decoder = JSONDecoder()

    init(baseURL: URL = APIClient.defaultBaseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func workoutMerges(account: QuantivitaAccount) async throws -> WorkoutMergeState {
        try await request(path: "/api/users/\(escaped(account.accountId))/workout-merges", token: account.syncToken)
    }
    func previewMerge(account: QuantivitaAccount, ids: [String], strategy: String) async throws -> WorkoutMergePreview {
        try await request(path: "/api/users/\(escaped(account.accountId))/workout-merges/preview", method: "POST", token: account.syncToken, body: ["workoutIds": ids, "strategy": strategy])
    }
    func mergeWorkouts(account: QuantivitaAccount, ids: [String], strategy: String) async throws -> WorkoutMergeState {
        try await request(path: "/api/users/\(escaped(account.accountId))/workout-merges", method: "POST", token: account.syncToken, body: ["workoutIds": ids, "strategy": strategy])
    }
    func undoMerge(account: QuantivitaAccount, id: String) async throws -> WorkoutMergeState {
        try await request(path: "/api/users/\(escaped(account.accountId))/workout-merges/\(escaped(id))/undo", method: "POST", token: account.syncToken)
    }

    func register(_ account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/accounts/register", method: "POST",
            body: ["accountId": account.accountId, "syncToken": account.syncToken, "appleLinked": account.isAppleLinked]
        ) as EmptyResponse
    }

    func deleteAccount(_ account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))", method: "DELETE", token: account.syncToken
        ) as EmptyResponse
    }

    func progressaStatus(account: QuantivitaAccount) async throws -> Bool {
        let response: ProgressaStatusResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/progressa", token: account.syncToken
        )
        return response.connected
    }

    func exchangeProgressaCode(_ code: String, account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/progressa/exchange",
            method: "POST", token: account.syncToken, body: ["code": code]
        ) as EmptyResponse
    }

    func disconnectProgressa(account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/progressa",
            method: "DELETE", token: account.syncToken
        ) as EmptyResponse
    }

    func stravaStatus(account: QuantivitaAccount) async throws -> StravaStatusResponse {
        try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava", token: account.syncToken
        )
    }

    func stravaAuthorizeURL(account: QuantivitaAccount, state: String) async throws -> URL {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/users/\(account.accountId)/integrations/strava/authorize-url"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "state", value: state)]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(account.syncToken)", forHTTPHeaderField: "Authorization")
        let response = try decoder.decode(StravaAuthorizeResponse.self, from: try await data(for: request))
        guard let url = URL(string: response.url) else { throw APIError.invalidResponse }
        return url
    }

    func exchangeStravaCode(_ code: String, scopes: [String], account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava/exchange",
            method: "POST", token: account.syncToken, body: ["code": code, "scope": scopes.joined(separator: ",")]
        ) as EmptyResponse
    }

    func disconnectStrava(account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava",
            method: "DELETE", token: account.syncToken
        ) as EmptyResponse
    }

    func stravaQueue(account: QuantivitaAccount) async throws -> StravaQueueResponse {
        try await request(path: "/api/users/\(escaped(account.accountId))/integrations/strava/queue", token: account.syncToken)
    }

    func stravaQueueItem(_ id: String, account: QuantivitaAccount) async throws -> StravaQueueItem {
        try await request(path: "/api/users/\(escaped(account.accountId))/integrations/strava/queue/\(escaped(id))", token: account.syncToken)
    }

    func stravaWorkout(_ id: String, account: QuantivitaAccount) async throws -> Workout {
        try await request(path: "/api/users/\(escaped(account.accountId))/integrations/strava/queue/\(escaped(id))/workout", token: account.syncToken)
    }

    func uploadToStrava(account: QuantivitaAccount, workout: Workout, tcx: String?, options: StravaUploadOptions = StravaUploadOptions()) async throws -> StravaQueueItem {
        var body: [String: Any] = [
            "workoutId": workout.id, "utcOffset": TimeZone.current.secondsFromGMT(for: workout.startTime), "tcx": tcx as Any? ?? NSNull(),
        ]
        if let optionsBody = options.asRequestBody { body["options"] = optionsBody }
        return try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava/upload",
            method: "POST", token: account.syncToken, body: body
        )
    }

    /// Resolves each Progressa exercise name against the account's saved overrides, so the
    /// Upload sheet can flag unmapped exercises before the user attempts an upload.
    func stravaExerciseMappingStatus(names: [String], account: QuantivitaAccount) async throws -> [String: String?] {
        guard !names.isEmpty else { return [:] }
        let query = names.joined(separator: ",").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let response: StravaExerciseMappingStatusResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava/exercise-mapping/status?names=\(query)",
            token: account.syncToken
        )
        return response.matches.reduce(into: [String: String?]()) { dict, match in dict[match.name] = match.stravaType }
    }

    func stravaUploadStatus(_ uploadId: String, account: QuantivitaAccount) async throws -> StravaUploadStatusResponse {
        try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava/uploads/\(escaped(uploadId))",
            token: account.syncToken
        )
    }

    func stravaExerciseTypes(account: QuantivitaAccount) async throws -> [String] {
        let response: StravaExerciseTypesResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava/exercise-types",
            token: account.syncToken
        )
        return response.types
    }

    func saveStravaExerciseMapping(name: String, stravaType: String, account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava/exercise-mapping",
            method: "POST", token: account.syncToken, body: ["name": name, "stravaType": stravaType]
        ) as EmptyResponse
    }

    func progressIndex(account: QuantivitaAccount, from: String?, to: String?) async throws -> StrengthIndex {
        var components = URLComponents(url: baseURL.appendingPathComponent("api/users/\(account.accountId)/integrations/progressa/progress-index"), resolvingAgainstBaseURL: false)!
        components.queryItems = [from.map { URLQueryItem(name: "from", value: $0) }, to.map { URLQueryItem(name: "to", value: $0) }].compactMap { $0 }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(account.syncToken)", forHTTPHeaderField: "Authorization")
        return try decoder.decode(StrengthIndex.self, from: await data(for: request))
    }

    func fetchProgressaWorkouts(account: QuantivitaAccount, from: Date?, to: Date) async throws -> [Workout] {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/users/\(account.accountId)/integrations/progressa/workouts"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            from.map { URLQueryItem(name: "from", value: $0.ISO8601Format()) },
            URLQueryItem(name: "to", value: to.ISO8601Format()),
        ].compactMap { $0 }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(account.syncToken)", forHTTPHeaderField: "Authorization")
        let data = try await data(for: request)
        return try decoder.decode(WorkoutResponse.self, from: data).workouts
    }

    // MARK: - Training tab write parity (§2.10)
    // Unlike fetchProgressaWorkouts above (a proxy to Progressa's own HTTP API), every
    // method below reads/writes Progressa's shared Postgres tables directly via the
    // homeserver's /training/* routes (services/quantivita-mcp/server/src/shared-db.js),
    // so a workout logged here is genuine Progressa data, not a synced copy.

    func fetchTrainingWorkouts(account: QuantivitaAccount) async throws -> [Workout] {
        // Server wraps this as { workouts: [...] } (server.js's training/workouts GET route),
        // same as fetchProgressaWorkouts above — decoding straight to [Workout] here always
        // failed with a top-level type-mismatch ("isn't in the correct format").
        let response: WorkoutResponse = try await request(path: "/api/users/\(escaped(account.accountId))/training/workouts", token: account.syncToken)
        return response.workouts
    }

    func createTrainingWorkout(title: String, startTime: Date = .now, account: QuantivitaAccount) async throws -> TrainingWorkout {
        let response: TrainingWorkoutResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts", method: "POST", token: account.syncToken,
            body: trainingWorkoutPayload(title: title, startTime: startTime)
        )
        return response.workout
    }

    // A server-assigned id would mean a request whose response never arrived (though the
    // insert went through) always reads as failed; sending our own here lets a retry upsert
    // onto the same row instead of risking a second one. Exposed (like workoutPayload above)
    // so a test can assert the id is always present and non-empty, never sent as null.
    func trainingWorkoutPayload(title: String, startTime: Date) -> [String: Any] {
        ["id": UUID().uuidString, "title": title, "startTime": startTime.ISO8601Format()]
    }

    func deleteTrainingWorkout(_ workoutId: String, account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))",
            method: "DELETE", token: account.syncToken
        ) as EmptyResponse
    }

    /// Ends the SAME workout row `createTrainingWorkout` made (never a second insert) by
    /// setting end_time — the only thing Progressa's own "in progress" state checks.
    func finishTrainingWorkout(_ workoutId: String, endTime: Date = .now, account: QuantivitaAccount) async throws -> TrainingWorkout {
        let response: TrainingWorkoutResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))",
            method: "PATCH", token: account.syncToken, body: ["endTime": endTime.ISO8601Format()]
        )
        return response.workout
    }

    /// A workout left open on the server with no matching local session (app reinstalled,
    /// or a finish that never reached the server) — nil when there is none.
    func fetchActiveTrainingWorkout(account: QuantivitaAccount) async throws -> TrainingWorkout? {
        let response: OptionalTrainingWorkoutResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/active", token: account.syncToken
        )
        return response.workout
    }

    func searchTrainingExercises(query: String, account: QuantivitaAccount) async throws -> [TrainingExerciseOption] {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/users/\(account.accountId)/training/exercises"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(account.syncToken)", forHTTPHeaderField: "Authorization")
        return try decoder.decode(TrainingExercisesResponse.self, from: await data(for: request)).exercises
    }

    func createTrainingCustomExercise(name: String, weightType: String, account: QuantivitaAccount) async throws -> TrainingExerciseOption {
        let response: TrainingCustomExerciseResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/exercises", method: "POST", token: account.syncToken,
            body: ["name": name, "weightType": weightType]
        )
        return response.exercise
    }

    func addTrainingExercise(
        workoutId: String, exerciseId: String, sortOrder: Int, sets: [TrainingSetInput], account: QuantivitaAccount
    ) async throws -> TrainingExerciseResult {
        try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))/exercises",
            method: "POST", token: account.syncToken,
            body: trainingExercisePayload(exerciseId: exerciseId, sortOrder: sortOrder, sets: sets)
        )
    }

    // id client-generated, same reasoning as trainingWorkoutPayload above.
    func trainingExercisePayload(exerciseId: String, sortOrder: Int, sets: [TrainingSetInput]) -> [String: Any] {
        ["id": UUID().uuidString, "exerciseId": exerciseId, "sortOrder": sortOrder, "sets": sets.map(trainingSetPayload)]
    }

    func addTrainingSet(
        workoutId: String, exerciseId: String, exerciseBlockId: String, set: TrainingSetInput, account: QuantivitaAccount
    ) async throws -> TrainingSetRecord {
        let response: TrainingSetResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/sets", method: "POST", token: account.syncToken,
            body: trainingSetCreatePayload(workoutId: workoutId, exerciseId: exerciseId, exerciseBlockId: exerciseBlockId, set: set)
        )
        return response.set
    }

    func trainingSetCreatePayload(workoutId: String, exerciseId: String, exerciseBlockId: String, set: TrainingSetInput) -> [String: Any] {
        [
            "id": UUID().uuidString, "workoutId": workoutId, "exerciseId": exerciseId, "exerciseBlockId": exerciseBlockId,
            "set": trainingSetPayload(set),
        ]
    }

    func updateTrainingSet(_ setId: String, set: TrainingSetInput, account: QuantivitaAccount) async throws -> TrainingSetRecord {
        let response: TrainingSetResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/sets/\(escaped(setId))",
            method: "PATCH", token: account.syncToken, body: trainingSetPayload(set)
        )
        return response.set
    }

    func deleteTrainingSet(_ setId: String, account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/sets/\(escaped(setId))",
            method: "DELETE", token: account.syncToken
        ) as EmptyResponse
    }

    private func trainingSetPayload(_ set: TrainingSetInput) -> [String: Any] {
        [
            "weightKg": set.weightKg as Any? ?? NSNull(), "reps": set.reps as Any? ?? NSNull(),
            "rir": set.rir as Any? ?? NSNull(), "side": set.side as Any? ?? NSNull(), "isWarmup": set.isWarmup,
        ]
    }

    func ingest(
        account: QuantivitaAccount, summary: HealthSummary, recovery: RecoveryResult,
        workouts: [Workout], weightHistory: [WeightSample] = [],
        completedEnergyDays: [[String: Any]] = []
    ) async throws {
        let date = Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let daily: [String: Any] = [
            "date": date, "recoveryScore": recovery.score,
            "sleepScore": recovery.contributors["sleep"].flatMap { $0 } as Any? ?? NSNull(),
            "sleepMinutes": summary.sleepMinutes, "hrvMs": summary.hrvMs,
            "restingHeartBpm": summary.restingHeartBpm,
            "respiratoryRate": summary.respiratoryRate,
            "oxygenSaturation": summary.oxygenSaturation,
            "activeEnergyKcal": summary.activeEnergyKcal,
            "basalEnergyKcal": summary.basalEnergyKcal,
            "dietaryEnergyKcal": summary.dietaryEnergyKcal,
            "dietaryWaterMl": summary.dietaryWaterMl,
            "dietaryCarbohydratesG": summary.dietaryCarbohydratesG,
            "dietaryProteinG": summary.dietaryProteinG,
            "dietaryFatG": summary.dietaryFatG,
            "bodyTemperatureC": summary.bodyTemperatureC,
            "wristTemperatureC": summary.wristTemperatureC,
            "steps": summary.steps,
        ]
        let profile: [String: Any] = [
            "birthYear": summary.birthYear, "birthMonth": summary.birthMonth,
            "birthDay": summary.birthDay, "biologicalSex": summary.biologicalSex,
            "bodyMassKg": summary.bodyMassKg, "heightCm": summary.heightCm,
            "bodyFatPercent": summary.bodyFatPercent,
        ]
        var payload: [String: Any] = [
            "profile": profile, "daily": completedEnergyDays + [daily] + weightDailyRows(weightHistory) + (summary.vo2MaxSamples ?? []).map {
                ["date": $0.time.formatted(.iso8601.year().month().day().dateSeparator(.dash)),
                 "vo2Max": $0.millilitersPerKilogramPerMinute,
                 "vo2MaxMeasuredAt": $0.time.ISO8601Format(), "vo2MaxSource": "healthkit"] as [String: Any]
            },
            "workouts": [],
        ]
        for batch in try Self.workoutBatches(workouts.map(workoutPayload), base: payload) {
            payload["workouts"] = batch
            _ = try await request(
                path: "/api/users/\(escaped(account.accountId))/ingest", method: "POST",
                token: account.syncToken, body: payload
            ) as EmptyResponse
        }
    }

    /// Count each row once. Keep comfortably below Express's 2 MB body limit.
    static func workoutBatches(_ rows: [[String: Any]], base: [String: Any], limit: Int = 1_500_000) throws -> [[[String: Any]]] {
        let overhead = try JSONSerialization.data(withJSONObject: base).count
        guard overhead < limit else { throw APIError.payloadTooLarge }
        var batches: [[[String: Any]]] = []
        var batch: [[String: Any]] = []
        var bytes = overhead
        for row in rows {
            let size = try JSONSerialization.data(withJSONObject: row).count
            guard overhead + size <= limit else { throw APIError.payloadTooLarge }
            if bytes + size + (batch.isEmpty ? 0 : 1) > limit {
                batches.append(batch)
                batch = []
                bytes = overhead
            }
            bytes += size + (batch.isEmpty ? 0 : 1)
            batch.append(row)
        }
        if !batch.isEmpty || batches.isEmpty { batches.append(batch) }
        return batches
    }

    private func weightDailyRows(_ samples: [WeightSample]) -> [[String: Any]] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return samples.map { ["date": formatter.string(from: $0.date), "bodyMassKg": $0.kg] }
    }

    func workoutPayload(_ workout: Workout) -> [String: Any] {
        var payload: [String: Any] = [
            "id": workout.id, "source": workout.source,
            "externalWorkoutId": workout.externalWorkoutId as Any,
            "title": workout.title, "startTime": workout.startTime.ISO8601Format(),
            "durationMinutes": workout.effectiveDurationMinutes,
            "energyKcal": workout.effectiveEnergyKcal,
            "totalEnergyKcal": workout.totalEnergyKcal,
            "distanceMeters": workout.distanceMeters,
            "averageHeartRate": workout.averageHeartRate > 0 ? workout.averageHeartRate as Any : NSNull(),
            "maxHeartRate": workout.maxHeartRate > 0 ? workout.maxHeartRate as Any : NSNull(), "typeCode": workout.typeCode,
            "hasRoute": workout.hasRoute,
        ]
        if let details = workout.progressaDetails,
           let data = try? JSONEncoder().encode(details),
           let object = try? JSONSerialization.jsonObject(with: data) {
            payload["progressaDetails"] = object
        }
        payload["elevationGainMeters"] = workout.elevationGainMeters
        payload["elapsedDurationMinutes"] = workout.elapsedDurationMinutes
        if workout.distanceAvailable == false { payload["distanceMeters"] = NSNull() }
        if workout.energyAvailable == false { payload["energyKcal"] = NSNull(); payload["totalEnergyKcal"] = NSNull() }
        payload["avgPowerWatts"] = workout.avgPowerWatts as Any? ?? NSNull()
        payload["maxPowerWatts"] = workout.maxPowerWatts as Any? ?? NSNull()
        payload["normalizedPowerWatts"] = workout.normalizedPowerWatts as Any? ?? NSNull()
        payload["avgCadenceRpm"] = workout.avgCadenceRpm as Any? ?? NSNull()
        payload["maxCadenceRpm"] = workout.maxCadenceRpm as Any? ?? NSNull()
        payload["provider"] = workout.provider as Any? ?? NSNull()
        payload["importedVia"] = workout.importedVia as Any? ?? NSNull()
        payload["distanceAvailable"] = workout.distanceAvailable as Any? ?? NSNull()
        payload["energyAvailable"] = workout.energyAvailable as Any? ?? NSNull()
        payload["sourceName"] = workout.sourceName
        payload["sourceBundleIdentifier"] = workout.sourceBundleIdentifier
        if let telemetry = workout.telemetry,
           let data = try? JSONEncoder().encode(telemetry),
           let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            payload.merge(fields) { _, measured in measured }
        }
        return payload
    }

    private func request<T: Decodable>(
        path: String, method: String = "GET", token: String? = nil,
        body: [String: Any]? = nil
    ) async throws -> T {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data = try await data(for: request)
        if T.self == EmptyResponse.self, data.isEmpty { return EmptyResponse() as! T }
        return try decoder.decode(T.self, from: data)
    }

    private func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard 200..<300 ~= response.statusCode else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? "Request failed"
            throw APIError.server(response.statusCode, message)
        }
        return data
    }

    private func escaped(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value }
}

private struct EmptyResponse: Codable {}
private struct ProgressaStatusResponse: Codable { let connected: Bool }
struct StravaStatusResponse: Codable {
    let connected: Bool
    let canUpload: Bool
    let needsReauthorization: Bool
    let scopes: [String]?
}
private struct StravaAuthorizeResponse: Codable { let url: String }
private struct StravaUploadResponse: Codable { let uploadId: String? }
struct StravaUploadStatusResponse: Codable { let state: String; let activityId: String?; let error: String? }
private struct StravaExerciseTypesResponse: Decodable { let types: [String] }
private struct WorkoutResponse: Codable { let workouts: [Workout] }
private struct TrainingWorkoutResponse: Codable { let workout: TrainingWorkout }
private struct OptionalTrainingWorkoutResponse: Codable { let workout: TrainingWorkout? }
private struct TrainingExercisesResponse: Codable { let exercises: [TrainingExerciseOption] }
private struct TrainingCustomExerciseResponse: Codable { let exercise: TrainingExerciseOption }
private struct TrainingSetResponse: Codable { let set: TrainingSetRecord }

/// Upload-sheet choices the redesign's Upload screen collects before sending a workout to
/// Strava. All fields are optional server-side; omitting one keeps the previous fixed behavior.
struct StravaUploadOptions {
    var title: String?
    var visibility: String? // "everyone" | "followers_only" | "only_me"
    var sportType: String?
    var includeHeartRateAndCalories = true
    var includeExerciseSets = true
    var includeDescriptionSummary = true

    var asRequestBody: [String: Any]? {
        var body: [String: Any] = [
            "includeHeartRateAndCalories": includeHeartRateAndCalories,
            "includeExerciseSets": includeExerciseSets,
            "includeDescriptionSummary": includeDescriptionSummary,
        ]
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty { body["title"] = title }
        if let visibility { body["visibility"] = visibility }
        if let sportType { body["sportType"] = sportType }
        return body
    }
}

private struct StravaExerciseMappingStatusResponse: Decodable {
    struct Match: Decodable { let name: String; let stravaType: String? }
    let matches: [Match]
}

struct StravaQueueResponse: Decodable { let items: [StravaQueueItem] }
struct StravaQueueItem: Decodable, Identifiable {
    let id: String
    let title: String
    let startTime: String
    var state: String
    var error: String?
    var activityId: String?
    var unmappedExercises: [String]?
    var startDate: Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: startTime) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: startTime)
    }
    var isPending: Bool { state != "ready" && state != "existing" }
    var canUpload: Bool { state == "pending" || state == "failed" }
    var canCheck: Bool { state == "processing" || state == "uncertain" }
    var statusLabel: String {
        switch state {
        case "ready", "existing": return "On Strava"
        case "uploading": return "Uploading…"
        case "processing": return "Processing on Strava…"
        case "failed": return "Upload failed"
        case "uncertain": return "Checking acceptance required"
        case "blocked": return "Needs review"
        default: return "Ready to upload"
        }
    }
}
