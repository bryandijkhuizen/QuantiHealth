import ActivityKit
import UIKit

/// What one Live Activity shows, without ActivityKit so it can be tested.
struct LiveActivityItem: Equatable {
    var id: String
    var isOutdoor = false
    var symbol: String
    var title: String
    /// The timer counts from here; for an outdoor workout pauses are already added.
    var timerStart: Date
    var pausedElapsed: TimeInterval?
    var loggedSets = 0
    var exerciseName: String?
    var restEndsAt: Date?
    var distanceMeters: Double?
    var heartRate: Int?
    var heartRateUntil: Date?

    static func strength(_ workout: ProgressaWorkout, rest: RestCountdown?, heartRate: HeartRateReading?, now: Date) -> LiveActivityItem? {
        guard workout.isInProgress, let start = workout.startedAt else { return nil }
        var item = LiveActivityItem(id: workout.id, symbol: "dumbbell", title: String(workout.title.prefix(80)), timerStart: start)
        item.loggedSets = workout.totalSets
        item.exerciseName = workout.exercises.last { !$0.sets.isEmpty }.map { String($0.name.prefix(80)) }
        item.restEndsAt = rest.flatMap { $0.isOver(at: now) ? nil : $0.endsAt }
        item.set(heartRate, now: now)
        return item
    }

    static func outdoor(id: String, activity: RecordingActivity, track: OutdoorTrack, isPaused: Bool, heartRate: HeartRateReading?, now: Date) -> LiveActivityItem {
        let paused = track.pauses.reduce(0) { $0 + ($1.end?.timeIntervalSince($1.start) ?? 0) }
        var item = LiveActivityItem(
            id: id, isOutdoor: true, symbol: activity.systemImage, title: activity.rawValue,
            timerStart: track.startedAt.addingTimeInterval(paused)
        )
        if isPaused { item.pausedElapsed = track.elapsed(at: now) }
        item.distanceMeters = track.distanceMeters
        item.set(heartRate, now: now)
        return item
    }

    private mutating func set(_ reading: HeartRateReading?, now: Date) {
        heartRate = reading?.current(at: now)
        heartRateUntil = heartRate == nil ? nil : reading?.expiresAt
    }

    /// Heart rate and distance change all the time; everything else is shown at once.
    var withoutMeasurements: LiveActivityItem {
        var copy = self
        copy.distanceMeters = nil; copy.heartRate = nil; copy.heartRateUntil = nil
        return copy
    }
}

/// Serialize ActivityKit updates so a late update cannot resurrect an ended workout.
@MainActor
final class WorkoutLiveActivity {
    /// iOS limits how often an activity may change.
    static let measurementInterval: TimeInterval = 5
    private static let lifetime: TimeInterval = 8 * 3_600

    private var desired: [LiveActivityItem] = []
    private var shown: [LiveActivityItem] = []
    private var shownAt = Date.distantPast
    private var revision = 0
    private var worker: Task<Void, Never>?

    /// `retry` also starts an activity that could not start before, such as while in the background.
    func sync(_ items: [LiveActivityItem], retry: Bool = false) {
        guard items != desired || retry || revision == 0 else { return }
        desired = items
        revision += 1
        guard worker == nil else { return }
        worker = Task {
            var processed = -1
            while processed != revision {
                let wait = Self.delay(from: shown, to: desired, shownAt: shownAt, now: .now)
                // In short steps, so a pause or a new set never waits for a measurement.
                if wait > 0 { try? await Task.sleep(for: .seconds(min(wait, 0.5))); continue }
                processed = revision
                let next = desired
                if #available(iOS 16.2, *) { await apply(next) }
                shown = next
                shownAt = .now
            }
            worker = nil
        }
    }

    static func delay(from shown: [LiveActivityItem], to next: [LiveActivityItem], shownAt: Date, now: Date) -> TimeInterval {
        guard shown.map(\.withoutMeasurements) == next.map(\.withoutMeasurements), shown != next else { return 0 }
        return max(0, measurementInterval - now.timeIntervalSince(shownAt))
    }

    @available(iOS 16.2, *)
    private func apply(_ items: [LiveActivityItem]) async {
        for activity in Activity<WorkoutActivityAttributes>.activities where !items.contains(where: { $0.id == activity.attributes.workoutID }) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        for item in items {
            let state = WorkoutActivityAttributes.ContentState(
                title: item.title, startedAt: item.timerStart, loggedSets: item.loggedSets, exerciseName: item.exerciseName, endedAt: nil,
                pausedElapsed: item.pausedElapsed, restEndsAt: item.restEndsAt, distanceMeters: item.distanceMeters,
                heartRate: item.heartRate, heartRateUntil: item.heartRateUntil
            )
            // Going stale redraws the activity, which takes an ended rest or an old heart rate away.
            let limit = item.timerStart.addingTimeInterval(Self.lifetime)
            let stale = [item.restEndsAt, item.heartRateUntil].compactMap { $0 }.filter { $0 > .now }.reduce(limit, min)
            let content = ActivityContent(state: state, staleDate: stale)
            if let activity = Activity<WorkoutActivityAttributes>.activities.first(where: { $0.attributes.workoutID == item.id }) {
                await activity.update(content)
            } else if ActivityAuthorizationInfo().areActivitiesEnabled, UIApplication.shared.applicationState == .active, limit > .now {
                // Live Activities are optional; a denied request must never prevent workout logging.
                let attributes = WorkoutActivityAttributes(workoutID: item.id, isOutdoor: item.isOutdoor ? true : nil, symbol: item.symbol)
                _ = try? Activity.request(attributes: attributes, content: content, pushType: nil)
            }
        }
    }
}
