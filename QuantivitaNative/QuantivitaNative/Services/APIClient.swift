import Foundation

/// What's already running, per shared-db.js's buildActiveWorkoutConflictError — carried
/// through so the client can offer Resume/Finish/Discard on the actual workout Progressa
/// already has open, not just display its message as plain text (dec11 handoff problem 3).
struct ActiveWorkoutConflict {
    let workoutId: String
    let title: String?
    let startedAt: Date?
}

enum APIError: LocalizedError {
    case invalidResponse
    case payloadTooLarge
    case server(Int, String)
    case activeWorkoutConflict(ActiveWorkoutConflict)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "The server returned an invalid response."
        case .payloadTooLarge: return "One Health export exceeds the upload limit. No data was removed; try a smaller date range."
        case let .server(code, message): return "Server error \(code): \(message)"
        case .activeWorkoutConflict: return "A workout is already in progress."
        }
    }

    var statusCode: Int? { if case let .server(code, _) = self { return code }; return nil }
}

final class APIClient {
    static let productionBaseURL = URL(string: "https://api.quantivita.bryandijkh.com")!
    static let defaultBaseURL = resolveBaseURL(override: UserDefaults.standard.string(forKey: "QuantivitaAPIBaseURL"))

    /// Debug builds may point at another server (staging) with the launch argument
    /// `-QuantivitaAPIBaseURL https://…`; release builds always use production.
    static func resolveBaseURL(override: String?) -> URL {
        #if DEBUG
        if let override, let url = URL(string: override), url.scheme == "https", url.host != nil {
            return url
        }
        #endif
        return productionBaseURL
    }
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

    // Hard link (docs/progressa-integration.md §10.8).
    func sharedSignInConfig() async throws -> SharedSignInConfig {
        try await request(path: "/api/auth/shared-signin")
    }

    func bindSharedIdentity(account: QuantivitaAccount, accessToken: String) async throws -> SharedIdentityResponse {
        try await request(
            path: "/api/users/\(escaped(account.accountId))/identity", method: "POST",
            token: account.syncToken, body: ["accessToken": accessToken]
        )
    }

    func mergeSharedIdentity(account: QuantivitaAccount, accessToken: String, targetAccessToken: String) async throws -> SharedIdentityResponse {
        try await request(
            path: "/api/users/\(escaped(account.accountId))/identity/merge", method: "POST",
            token: account.syncToken, body: ["accessToken": accessToken, "targetAccessToken": targetAccessToken]
        )
    }

    func deleteAccount(_ account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))", method: "DELETE", token: account.syncToken
        ) as EmptyResponse
    }

    func progressaStatus(account: QuantivitaAccount) async throws -> ProgressaStatus {
        try await request(path: "/api/users/\(escaped(account.accountId))/integrations/progressa", token: account.syncToken)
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

    /// Batch-match HealthKit workouts against Strava activities. Returns per-workout status
    /// (matched/unmatched/error) — never throws for an individual non-match, only for a
    /// request-level failure (e.g. Strava not connected).
    func enrichStravaWorkouts(
        _ items: [(healthKitId: String, startTime: Date, elapsedSeconds: Double)], account: QuantivitaAccount
    ) async throws -> [StravaEnrichmentMatch] {
        let payload: [String: Any] = [
            "workouts": items.map {
                ["healthKitId": $0.healthKitId, "startTime": $0.startTime.ISO8601Format(), "elapsedSeconds": $0.elapsedSeconds]
            },
        ]
        let response: StravaEnrichMatchResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava/enrich",
            method: "POST", token: account.syncToken, body: payload
        )
        return response.results
    }

    func stravaEnrichment(forHealthKitId healthKitId: String, account: QuantivitaAccount) async throws -> StravaEnrichment {
        try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava/enrichment/\(escaped(healthKitId))",
            token: account.syncToken
        )
    }

    func stravaAthlete(account: QuantivitaAccount) async throws -> StravaAthlete {
        try await request(
            path: "/api/users/\(escaped(account.accountId))/integrations/strava/athlete", token: account.syncToken
        )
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

    /// Strength history for Strength progress: training workouts since `from`, up to the
    /// server's 200-workout cap (shared-db.js readSharedWorkouts).
    func fetchTrainingWorkouts(account: QuantivitaAccount, from: Date) async throws -> [Workout] {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/users/\(escaped(account.accountId))/training/workouts"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "from", value: from.ISO8601Format()),
            URLQueryItem(name: "limit", value: "200"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(account.syncToken)", forHTTPHeaderField: "Authorization")
        let data = try await data(for: request)
        return try decoder.decode(WorkoutResponse.self, from: data).workouts
    }

    func createTrainingWorkout(title: String, startTime: Date = .now, account: QuantivitaAccount) async throws -> TrainingWorkout {
        let response: TrainingWorkoutResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts", method: "POST", token: account.syncToken,
            body: ["title": title, "startTime": startTime.ISO8601Format()]
        )
        return response.workout
    }

    func deleteTrainingWorkout(_ workoutId: String, account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))",
            method: "DELETE", token: account.syncToken
        ) as EmptyResponse
    }

    /// Dec 11 handoff part 2: editing an already-saved workout's name and/or start/end
    /// time. Only the fields actually passed are sent, so this can rename without touching
    /// the times and vice versa.
    func updateTrainingWorkout(_ workoutId: String, title: String? = nil, startTime: Date? = nil, endTime: Date? = nil, account: QuantivitaAccount) async throws -> TrainingWorkout {
        var body: [String: Any] = [:]
        if let title { body["title"] = title }
        if let startTime { body["startTime"] = startTime.ISO8601Format() }
        if let endTime { body["endTime"] = endTime.ISO8601Format() }
        let response: TrainingWorkoutResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))",
            method: "PATCH", token: account.syncToken, body: body
        )
        return response.workout
    }

    /// The editable shape (real block/set ids) — for the edit screen only; every other
    /// screen keeps using fetchTrainingWorkouts' aggregated-by-exercise-name shape.
    func fetchTrainingWorkoutDetail(workoutId: String, account: QuantivitaAccount) async throws -> TrainingWorkoutDetail {
        try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))/detail",
            token: account.syncToken
        )
    }

    func deleteTrainingExercise(workoutId: String, blockId: String, account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))/exercises/\(escaped(blockId))",
            method: "DELETE", token: account.syncToken
        ) as EmptyResponse
    }

    func reorderTrainingExercises(workoutId: String, blockIds: [String], account: QuantivitaAccount) async throws {
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))/exercises/order",
            method: "PATCH", token: account.syncToken, body: ["blockIds": blockIds]
        ) as ReorderExercisesResponse
    }

    func replaceTrainingExercise(workoutId: String, blockId: String, exerciseId: String, account: QuantivitaAccount) async throws -> TrainingExerciseBlock {
        let response: ReplaceExerciseResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))/exercises/\(escaped(blockId))",
            method: "PATCH", token: account.syncToken, body: ["exerciseId": exerciseId]
        )
        return response.block
    }

    /// Sets the shared workouts row's end_time — the one-active-workout-per-user constraint
    /// (a unique index on user_id where end_time is null) blocks the *next* Start otherwise,
    /// regardless of how this workout actually ended (iPhone Finish button or a watch End).
    /// Returns the server's read-back of the row (not just EmptyResponse/discarded) so the
    /// caller can verify end_time was actually set — dec11 handoff problem 1.
    @discardableResult
    func finishTrainingWorkout(_ workoutId: String, endTime: Date = .now, account: QuantivitaAccount) async throws -> TrainingWorkout {
        let response: TrainingWorkoutResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))/finish",
            method: "POST", token: account.syncToken, body: ["endTime": endTime.ISO8601Format()]
        )
        return response.workout
    }

    /// Links a training workout (its shared workouts-row id) to a Health workout the user
    /// recorded themselves, using that Health workout's exact start/end so the Log merges them.
    func linkTrainingWorkoutHealth(_ workoutId: String, health: Workout, account: QuantivitaAccount) async throws {
        var body: [String: Any] = [
            "startTime": health.startTime.ISO8601Format(),
            "endTime": health.startTime.addingTimeInterval(health.effectiveDurationMinutes * 60).ISO8601Format(),
            "durationMinutes": health.effectiveDurationMinutes,
            "typeCode": health.typeCode,
        ]
        if health.energyKcal > 0 { body["energyKcal"] = health.energyKcal }
        if health.distanceMeters > 0 { body["distanceMeters"] = health.distanceMeters }
        if health.averageHeartRate > 0 { body["averageHeartRate"] = health.averageHeartRate }
        if health.maxHeartRate > 0 { body["maxHeartRate"] = health.maxHeartRate }
        _ = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/workouts/\(escaped(workoutId))/health-link",
            method: "PUT", token: account.syncToken, body: body
        ) as EmptyResponse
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
            body: ["exerciseId": exerciseId, "sortOrder": sortOrder, "sets": sets.map(trainingSetPayload)]
        )
    }

    func addTrainingSet(
        workoutId: String, exerciseId: String, exerciseBlockId: String, set: TrainingSetInput, account: QuantivitaAccount
    ) async throws -> TrainingSetRecord {
        let response: TrainingSetResponse = try await request(
            path: "/api/users/\(escaped(account.accountId))/training/sets", method: "POST", token: account.syncToken,
            body: [
                "workoutId": workoutId, "exerciseId": exerciseId, "exerciseBlockId": exerciseBlockId,
                "set": trainingSetPayload(set),
            ]
        )
        return response.set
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

    /// POST target for HealthWorkoutSync's incremental uploads. Returned as a request (not
    /// sent here) because the body may go out through a background URLSession upload task.
    func healthKitChangesRequest(account: QuantivitaAccount) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("/api/users/\(escaped(account.accountId))/healthkit/workouts"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(account.syncToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Per-workout Health/Strava/Progressa status for the log, plus the server's last Health sync.
    func healthSyncStatus(account: QuantivitaAccount) async throws -> HealthSyncStatusResponse {
        try await request(path: "/api/users/\(escaped(account.accountId))/healthkit/sync-status", token: account.syncToken)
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
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let message = json["error"] as? String ?? "Request failed"
            // handleTrainingError (server.js) includes `code` and, for this one case,
            // `activeWorkout` (id/title/start_time) alongside the clean message.
            if json["code"] as? String == "active_workout_exists",
               let activeWorkout = json["activeWorkout"] as? [String: Any],
               let workoutId = activeWorkout["id"] as? String {
                let startedAt = (activeWorkout["start_time"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
                throw APIError.activeWorkoutConflict(ActiveWorkoutConflict(
                    workoutId: workoutId, title: activeWorkout["title"] as? String, startedAt: startedAt
                ))
            }
            throw APIError.server(response.statusCode, message)
        }
        return data
    }

    private func escaped(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value }

    // MARK: - Training plans (server copy so AI assistants can create/edit plans via MCP)

    private static let planDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static let planEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private func planRequest(_ suffix: String, method: String = "GET", body: Data? = nil, account: QuantivitaAccount) async throws -> TrainingPlanSyncResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("/api/users/\(escaped(account.accountId))/training-plans\(suffix)"))
        request.httpMethod = method
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(account.syncToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        return try Self.planDecoder.decode(TrainingPlanSyncResponse.self, from: try await data(for: request))
    }

    func trainingPlans(account: QuantivitaAccount) async throws -> TrainingPlanSyncResponse {
        try await planRequest("", account: account)
    }

    /// Uploads the local library; the server merges it (AI edits made meanwhile win) and returns
    /// the result, which replaces the local copy.
    func syncTrainingPlans(_ library: TrainingPlanLibrary, account: QuantivitaAccount) async throws -> TrainingPlanSyncResponse {
        var upload = library
        upload.proposals = nil
        return try await planRequest("", method: "PUT", body: try Self.planEncoder.encode(upload), account: account)
    }

    /// Weekly goals calendar: strength sessions, runs and the streak per training week.
    func trainingProgress(account: QuantivitaAccount) async throws -> TrainingProgress {
        var request = URLRequest(url: baseURL.appendingPathComponent("/api/users/\(escaped(account.accountId))/training-progress"))
        request.timeoutInterval = 12
        request.setValue("Bearer \(account.syncToken)", forHTTPHeaderField: "Authorization")
        return try JSONDecoder().decode(TrainingProgress.self, from: try await data(for: request))
    }

    /// action: accept, dismiss or undo. `changeIndexes` nil accepts every change.
    func respondToPlanProposal(_ proposalId: String, action: String, changeIndexes: [Int]? = nil, account: QuantivitaAccount) async throws -> TrainingPlanSyncResponse {
        var body: [String: Any] = [:]
        if let changeIndexes { body["changeIndexes"] = changeIndexes }
        return try await planRequest(
            "/proposals/\(escaped(proposalId))/\(action)", method: "POST",
            body: try JSONSerialization.data(withJSONObject: body), account: account
        )
    }
}

private struct EmptyResponse: Codable {}
/// `shared`: Progressa is part of the same account (hard link), so there is nothing to connect
/// or disconnect. Older servers leave it out.
struct ProgressaStatus: Decodable, Equatable {
    let connected: Bool
    let shared: Bool

    init(connected: Bool, shared: Bool) {
        self.connected = connected
        self.shared = shared
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        connected = try container.decode(Bool.self, forKey: .connected)
        shared = try container.decodeIfPresent(Bool.self, forKey: .shared) ?? false
    }

    private enum CodingKeys: String, CodingKey { case connected, shared }
}
struct StravaStatusResponse: Codable {
    let connected: Bool
    let needsReauthorization: Bool
    let scopes: [String]?
}
private struct StravaAuthorizeResponse: Codable { let url: String }
struct StravaEnrichmentMatch: Codable { let healthKitId: String; let status: String; var stravaActivityId: String?; var error: String? }
private struct StravaEnrichMatchResponse: Codable { let results: [StravaEnrichmentMatch] }
struct StravaAthlete: Codable {
    var ftp: Double?
    var weightKg: Double?
    var heartRateZones: [StravaZoneBound]?
    var powerZones: [StravaZoneBound]?
    var fetchedAt: String?
}
struct StravaZoneBound: Codable { var min: Int?; var max: Int? }
private struct WorkoutResponse: Codable { let workouts: [Workout] }
private struct TrainingWorkoutResponse: Codable { let workout: TrainingWorkout }
private struct ReorderExercisesResponse: Codable { let workoutId: String; let blockIds: [String] }
private struct ReplaceExerciseResponse: Codable { let block: TrainingExerciseBlock }
private struct TrainingExercisesResponse: Codable { let exercises: [TrainingExerciseOption] }
private struct TrainingCustomExerciseResponse: Codable { let exercise: TrainingExerciseOption }
private struct TrainingSetResponse: Codable { let set: TrainingSetRecord }

