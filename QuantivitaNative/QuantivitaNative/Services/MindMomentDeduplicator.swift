import Foundation

/// A mindfulSession (or State of Mind) sample as read back from HealthKit — kept minimal and
/// HealthKit-free so MindMomentDeduplicator's merge rule is unit-testable without a real
/// HKHealthStore. MindKitService maps real HKCategorySample/HKStateOfMind objects into these.
struct RawMindfulSample: Equatable {
    var uuid: UUID
    var start: Date
    var end: Date
    /// The sample's HKSource bundle identifier — used only to recognize Quantivita's own
    /// samples; never trusted for any other app's identity beyond display.
    var sourceBundleId: String
    var sourceName: String
    /// Quantivita's own dedup tag (HKMetadataKeyExternalUUID in the real metadata dictionary),
    /// present only on samples Quantivita itself wrote.
    var externalId: String?
}

struct RawStateOfMindSample: Equatable {
    var uuid: UUID
    var date: Date
    var valence: Double
    var labels: [String]
}

/// Merges Quantivita's own local `MindSession` records with whatever HealthKit's merged query
/// across all sources returns, so a session that has already round-tripped through Health
/// never appears twice (once from our own local record, once from the Health sample it
/// produced) — "Geen dubbelingen" in docs/design/mind/PROMPT.md §2. Matching key is the same
/// externalId tag the live-workout feature already uses for its own dedup
/// (PhoneWorkoutMirroringService.quantivitaMetadata).
enum MindMomentDeduplicator {
    static let quantivitaBundleId = "com.quantivita.QuantivitaNative"

    static func moments(
        samples: [RawMindfulSample],
        stateOfMind: [RawStateOfMindSample],
        localSessions: [MindSession]
    ) -> [MindMoment] {
        let localById = Dictionary(uniqueKeysWithValues: localSessions.map { ($0.externalId, $0) })
        var consumedLocalIds = Set<String>()

        var result: [MindMoment] = samples.map { sample in
            let isOwn = sample.sourceBundleId == quantivitaBundleId
            let local = sample.externalId.flatMap { localById[$0] }
            if let local { consumedLocalIds.insert(local.externalId) }
            let source: MindMomentSource
            if isOwn {
                source = .quantivita
            } else if sample.sourceName.localizedCaseInsensitiveContains("mindfulness") {
                source = .appleMindfulness
            } else {
                source = .otherApp(sample.sourceName)
            }
            return MindMoment(
                id: sample.uuid.uuidString,
                date: sample.start,
                endDate: sample.end,
                source: source,
                kind: .session(durationMinutes: sample.end.timeIntervalSince(sample.start) / 60),
                quantivitaHeartRateStart: local?.heartRateStartBpm,
                quantivitaHeartRateEnd: local?.heartRateEndBpm,
                externalId: sample.externalId
            )
        }

        // A local session HealthKit hasn't reflected back yet (write still in flight, or this
        // device is offline) still needs to show up exactly once, not be silently missing.
        for local in localSessions where !consumedLocalIds.contains(local.externalId) {
            result.append(MindMoment(
                id: "local-\(local.id)",
                date: local.startedAt,
                endDate: local.endedAt,
                source: .quantivita,
                kind: .session(durationMinutes: local.durationMinutes),
                quantivitaHeartRateStart: local.heartRateStartBpm,
                quantivitaHeartRateEnd: local.heartRateEndBpm,
                externalId: local.externalId
            ))
        }

        result.append(contentsOf: stateOfMind.map { entry in
            MindMoment(
                id: entry.uuid.uuidString,
                date: entry.date,
                endDate: entry.date,
                source: .stateOfMind,
                kind: .stateOfMind(valence: entry.valence, labels: entry.labels),
                quantivitaHeartRateStart: nil,
                quantivitaHeartRateEnd: nil,
                externalId: nil
            )
        })

        return result.sorted { $0.date > $1.date }
    }
}
