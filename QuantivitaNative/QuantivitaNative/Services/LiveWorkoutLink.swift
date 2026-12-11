import Foundation

/// Pure decision logic for "should saving this live-recorded workout create a new
/// HKWorkout, or update one Quantivita already wrote?" — kept separate from
/// PhoneWorkoutMirroringService/HealthKitService (which do the actual HealthKit I/O) so it
/// can be unit tested without a real HealthKit store. Never resolves to a workout this
/// feature didn't write itself: updating or deleting must never touch another app's
/// (or the Apple Workout app's) recording.
enum LiveWorkoutLink {
    struct ExistingWorkout {
        let hkWorkoutUUID: UUID
        let externalId: String?
        /// True only for a workout carrying Quantivita's own HKMetadataKeyWorkoutBrandName.
        let isQuantivitaOwned: Bool
    }

    enum Resolution: Equatable {
        case create
        case update(hkWorkoutUUID: UUID)
    }

    /// `existing` should be every HKWorkout HealthKit already has for roughly this workout's
    /// time window (a cheap predicate query), not the whole history.
    static func resolution(for externalId: String, existing: [ExistingWorkout]) -> Resolution {
        guard let match = existing.first(where: { $0.isQuantivitaOwned && $0.externalId == externalId }) else {
            return .create
        }
        return .update(hkWorkoutUUID: match.hkWorkoutUUID)
    }

    static let workoutNameMetadataKey = "com.quantivita.workoutName"
    static let exerciseNamesMetadataKey = "com.quantivita.exerciseNames"
    static let totalSetsMetadataKey = "com.quantivita.totalSets"
    static let totalVolumeKgMetadataKey = "com.quantivita.totalVolumeKg"

    /// Quantivita's own custom HKWorkout metadata (Deel B §6: "eigen keys voor naam,
    /// oefeningen, sets, volume") — on top of the brand/externalId metadata every live
    /// recording already carries. Kept pure/HealthKit-free so it's unit testable; the caller
    /// merges this into whatever `defaultMetadata()`/`quantivitaMetadata()` already builds.
    static func sessionMetadata(name: String, exerciseNames: [String], totalSets: Int, totalVolumeKg: Double) -> [String: Any] {
        var metadata: [String: Any] = [
            workoutNameMetadataKey: name,
            totalSetsMetadataKey: totalSets,
            totalVolumeKgMetadataKey: totalVolumeKg,
        ]
        if !exerciseNames.isEmpty {
            metadata[exerciseNamesMetadataKey] = exerciseNames.joined(separator: ", ")
        }
        return metadata
    }
}
