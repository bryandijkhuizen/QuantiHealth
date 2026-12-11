import Foundation
import HealthKit

/// The mindfulSession HKCategorySample metadata shape, shared by MindKitService (iPhone,
/// no-watch path) and WatchMindManager (Watch path) so both devices tag "this is one of
/// ours" identically — same role as PhoneWorkoutMirroringService/WatchWorkoutManager each
/// having their own (but identically-shaped) quantivitaMetadata()/defaultMetadata(), except
/// here it's one shared function since both targets already compile this file.
enum MindHealthMetadata {
    static let brandKey = "QuantivitaMindBrand"
    static let brandValue = "Quantivita"
    static let typeKey = "QuantivitaMindType"
    static let heartRateAvgKey = "QuantivitaHeartRateAvgBpm"
    static let heartRateStartKey = "QuantivitaHeartRateStartBpm"
    static let heartRateEndKey = "QuantivitaHeartRateEndBpm"

    static func build(
        typeRawValue: String, externalId: String,
        heartRateAvgBpm: Double?, heartRateStartBpm: Double?, heartRateEndBpm: Double?
    ) -> [String: Any] {
        var metadata: [String: Any] = [
            HKMetadataKeyExternalUUID: externalId,
            brandKey: brandValue,
            typeKey: typeRawValue,
        ]
        if let heartRateAvgBpm { metadata[heartRateAvgKey] = heartRateAvgBpm }
        if let heartRateStartBpm { metadata[heartRateStartKey] = heartRateStartBpm }
        if let heartRateEndBpm { metadata[heartRateEndKey] = heartRateEndBpm }
        return metadata
    }
}

/// Watch ⇄ iPhone messages for Mindfulness, carried over the same WorkoutLinkMessenger
/// channel the live-workout feature already uses (WorkoutLinkMessenger.swift, compiled into
/// both targets) — no reason for a second WCSession wrapper.

/// iPhone → Watch: "the user tapped End/Discard on the mirrored session screen." Needed
/// (rather than just calling `.end()` on the mirrored HKWorkoutSession the way workouts do)
/// because Mind has a real behavioural difference between the two: End saves a
/// mindfulSession, Discard must not — see WatchMindManager.workoutSession(_:didChangeTo:).
struct WatchMindEndCommand: Codable {
    enum Kind: String, Codable { case save, discard }
    static let kind = "mindEndCommand"
    var action: Kind
    var externalId: String

    var asEventPayload: [String: Any] {
        guard let data = try? JSONEncoder().encode(self),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return ["kind": Self.kind, "payload": json]
    }

    static func decode(from event: [String: Any]) -> WatchMindEndCommand? {
        guard event["kind"] as? String == kind,
              let payload = event["payload"],
              let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return try? JSONDecoder().decode(WatchMindEndCommand.self, from: data)
    }
}

/// Watch → iPhone: once WatchMindManager actually saves the mindfulSession, the heart rate
/// stats it measured (the iPhone's own mirrored builder only ever reads a live average, not
/// start/end snapshots, since it never collects for itself) — needed for MindSummaryScreen.
struct WatchMindSessionSavedEvent: Codable {
    static let kind = "mindSessionSaved"
    var externalId: String
    var heartRateStartBpm: Double?
    var heartRateEndBpm: Double?
    var heartRateAvgBpm: Double?
    var guidedBreathCount: Int?

    var asEventPayload: [String: Any] {
        guard let data = try? JSONEncoder().encode(self),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return ["kind": Self.kind, "payload": json]
    }

    static func decode(from event: [String: Any]) -> WatchMindSessionSavedEvent? {
        guard event["kind"] as? String == kind,
              let payload = event["payload"],
              let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return try? JSONDecoder().decode(WatchMindSessionSavedEvent.self, from: data)
    }
}
