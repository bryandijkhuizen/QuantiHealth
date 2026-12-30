import Foundation
import HealthKit
import UIKit

/// Strength workouts are logged in Progressa now. A workout that was still running in an older
/// version when this one was installed is kept here until the user continues or finishes it, so
/// nothing typed is lost. Its saved sets are already in the shared database.
///
/// Can go once every install has been updated past this version.
@MainActor
final class TrainingHandoff: ObservableObject {
    static let shared = TrainingHandoff()
    static let snapshotKey = "activeWorkoutSession.snapshot"

    /// The part of the old session's saved state that is still needed.
    struct Leftover: Codable, Equatable {
        struct Row: Codable, Equatable { var id: String; var title: String }
        struct Exercise: Codable, Equatable {
            var id: String // workout_exercise_blocks id
            var exerciseId: String
            var name: String
            var sets: [Entry]
        }
        struct Entry: Codable, Equatable, Identifiable {
            var id: UUID
            var serverId: String?
            var weightKg: Double
            var reps: Int
            var rir: Double?
            var side: String?
            var isWarmup: Bool

            var input: TrainingSetInput { TrainingSetInput(weightKg: weightKg, reps: reps, rir: rir, side: side, isWarmup: isWarmup) }
        }

        var workout: Row
        var startedAt: Date
        var exercises: [Exercise]

        var savedSetCount: Int { exercises.reduce(0) { $0 + $1.sets.filter { $0.serverId != nil }.count } }
        /// Filled in but never saved. These can also be a plan's targets, so the user decides.
        var unsaved: [(exercise: Exercise, entry: Entry)] {
            exercises.flatMap { exercise in
                exercise.sets.filter { $0.serverId == nil && $0.input.isValidForEntry }.map { (exercise, $0) }
            }
        }
    }

    @Published private(set) var leftover: Leftover?
    @Published private(set) var savingSetId: UUID?
    @Published var error: String?

    /// A workout an older watch app is recording, mirrored to this iPhone.
    var watchRecording: HKWorkoutSession?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        leftover = defaults.data(forKey: Self.snapshotKey).flatMap { try? JSONDecoder().decode(Leftover.self, from: $0) }
        guard leftover != nil else { return }
        // A set logged on the watch before the update can still be on its way.
        WorkoutLinkMessenger.shared.addEventHandler { [weak self] event in
            guard let set = WatchLoggedSet(event: event) else { return }
            Task { @MainActor in self?.add(set) }
        }
    }

    func add(_ set: WatchLoggedSet) {
        guard var leftover, leftover.workout.id == set.workoutId,
              let index = leftover.exercises.firstIndex(where: { $0.exerciseId == set.exerciseId }),
              !leftover.exercises[index].sets.contains(where: { $0.id == set.clientId }) else { return }
        leftover.exercises[index].sets.append(Leftover.Entry(
            id: set.clientId, serverId: nil, weightKg: set.weightKg, reps: set.reps, rir: set.rir, side: nil, isWarmup: false
        ))
        store(leftover)
    }

    func save(_ entry: Leftover.Entry, of exercise: Leftover.Exercise, model: AppModel) async {
        guard let workoutId = leftover?.workout.id, savingSetId == nil else { return }
        savingSetId = entry.id
        defer { savingSetId = nil }
        error = await model.addTrainingSet(workoutId: workoutId, exerciseId: exercise.exerciseId, exerciseBlockId: exercise.id, set: entry.input)
        if error == nil { markSaved(entry.id) }
    }

    func markSaved(_ id: UUID) {
        guard var leftover else { return }
        for exercise in leftover.exercises.indices {
            for set in leftover.exercises[exercise].sets.indices where leftover.exercises[exercise].sets[set].id == id {
                leftover.exercises[exercise].sets[set].serverId = "saved"
            }
        }
        store(leftover)
    }

    /// Opens the workout in Progressa, where an unfinished one continues. Sets that were not saved
    /// stay here until the user has dealt with them.
    func continueInProgressa() async {
        guard let leftover else { return }
        guard await ProgressaApp.open(workoutId: leftover.workout.id) else {
            error = ProgressaApp.notInstalled
            return
        }
        error = nil
        if leftover.unsaved.isEmpty { clear() }
    }

    func finish(model: AppModel) async {
        guard let leftover else { return }
        // The older version started the watch along with the workout. Leave any other recording alone.
        if let recording = watchRecording, recording.workoutConfiguration.activityType == .traditionalStrengthTraining,
           let start = recording.startDate, abs(start.timeIntervalSince(leftover.startedAt)) < 5 * 60 {
            watchRecording = nil
            await end(recording)
        }
        await model.finishTrainingWorkout(leftover.workout.id)
        clear()
        await model.refreshTrainingWorkouts(showErrors: false)
    }

    /// The watch saves the workout when its session ends.
    private func end(_ session: HKWorkoutSession) async {
        // end() only works from .running or .stopped, not .paused.
        if session.state == .paused {
            session.resume()
            try? await Task.sleep(for: .milliseconds(300))
        }
        session.stopActivity(with: .now)
        session.end()
    }

    func clear() {
        defaults.removeObject(forKey: Self.snapshotKey)
        leftover = nil
        error = nil
    }

    private func store(_ value: Leftover) {
        leftover = value
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Self.snapshotKey) }
    }
}

/// A set logged in the watch app of an older version.
struct WatchLoggedSet: Codable, Equatable {
    var clientId: UUID
    var workoutId: String
    var exerciseId: String
    var weightKg: Double
    var reps: Int
    var rir: Double?
}

extension WatchLoggedSet {
    init?(event: [String: Any]) {
        guard event["kind"] as? String == "setLogged", let payload = event["payload"],
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let set = try? JSONDecoder().decode(WatchLoggedSet.self, from: data) else { return nil }
        self = set
    }
}

/// Opens the Progressa app. Needs `progressa` in Info.plist's LSApplicationQueriesSchemes.
@MainActor
enum ProgressaApp {
    static let notInstalled = "Progressa is not installed on this iPhone."

    /// False when Progressa is not installed. An unknown path just opens the app.
    static func open(workoutId: String? = nil) async -> Bool {
        guard let url = URL(string: workoutId.map { "progressa://workout/\($0)" } ?? "progressa://"),
              UIApplication.shared.canOpenURL(url) else { return false }
        return await UIApplication.shared.open(url)
    }
}
