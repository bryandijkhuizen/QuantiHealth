import Foundation

/// Background enrichment of HealthKit workouts whose source is Strava: matches each against
/// its Strava activity server-side, then fetches the cached enrichment (power, zones,
/// NP/best-powers/decoupling — StravaEnrichmentService on quantivita-mcp, StravaMetricsCalculator
/// here for the FTP-dependent part). Entirely separate from the Merge Center and from the
/// removed Strava upload feature: read-only, never writes to Strava. Mirrors MindKitService's
/// shape: a small, focused service with no HealthKit dependency of its own — AppModel calls
/// it, same as it owns HealthKitService.
final class StravaEnrichmentService {
    /// Strava's own iOS app bundle identifier, as written into every workout it exports to
    /// Apple Health via its own HealthKit integration. Not an Apple/Strava-documented value —
    /// cross-checked against third-party app-id listings, not a real device. Verify against
    /// an actual `HKSourceRevision.source.bundleIdentifier` from a Strava-written workout
    /// (or Settings > Health > Data Access & Devices > Strava on a device that has it) before
    /// this ships, since a wrong value means Strava workouts are silently never matched.
    static let stravaBundleIdentifier = "com.strava.stravaride"

    static func isFromStrava(_ workout: Workout) -> Bool {
        workout.sourceBundleIdentifier == stravaBundleIdentifier
    }

    /// A Strava-written workout without (complete) enrichment yet.
    static func needsEnrichment(_ workout: Workout) -> Bool {
        guard isFromStrava(workout) else { return false }
        guard let enrichment = workout.stravaEnrichment, enrichment.computed != nil else { return true }
        return enrichment.needsDeviceNameRefresh
    }

    private var inFlightHealthKitIds: Set<String> = []

    /// Matches + fetches enrichment for every Strava-sourced workout that doesn't have one
    /// yet. Returns only the workouts that gained new enrichment, so the caller can merge
    /// them into its own list rather than republishing everything. Never throws: a request
    /// failure just means nothing new gets returned this pass, to try again next refresh.
    func enrich(_ workouts: [Workout], api: APIClient, account: QuantivitaAccount) async -> [Workout] {
        let pending = workouts.filter {
            Self.needsEnrichment($0) && !inFlightHealthKitIds.contains($0.id)
        }
        guard !pending.isEmpty else { return [] }
        pending.forEach { inFlightHealthKitIds.insert($0.id) }
        defer { pending.forEach { inFlightHealthKitIds.remove($0.id) } }

        let items = pending.map {
            (healthKitId: $0.id, startTime: $0.startTime, elapsedSeconds: ($0.elapsedDurationMinutes ?? $0.durationMinutes) * 60)
        }
        guard let matches = try? await api.enrichStravaWorkouts(items, account: account) else { return [] }

        var enriched: [Workout] = []
        for match in matches where match.status == "matched" {
            guard let workout = pending.first(where: { $0.id == match.healthKitId }) else { continue }
            guard let enrichment = try? await api.stravaEnrichment(forHealthKitId: match.healthKitId, account: account),
                  enrichment.status == "matched" else { continue }
            var updated = workout
            updated.stravaEnrichment = enrichment
            enriched.append(updated)
        }
        return enriched
    }

    /// Carries forward enrichment a previous `enrich()` call attached, across a fresh
    /// HealthKit re-fetch that knows nothing about it — same role as
    /// ProgressaWorkoutLinker.preserveLinks for Progressa's own attached fields.
    static func preserveEnrichment(from cached: [Workout], on fresh: [Workout]) -> [Workout] {
        let byId = Dictionary(uniqueKeysWithValues: cached.compactMap { workout in
            workout.stravaEnrichment.map { (workout.id, $0) }
        })
        return fresh.map { workout in
            guard let enrichment = byId[workout.id] else { return workout }
            var updated = workout
            updated.stravaEnrichment = enrichment
            return updated
        }
    }
}
