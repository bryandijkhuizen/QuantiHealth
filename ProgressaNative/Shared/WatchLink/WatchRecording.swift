import Foundation

/// One recording in Apple Health on the watch, for one Progressa workout.
struct WatchRecordingRequest: Codable, Equatable {
    let workoutId: String
    let userId: String
    let activity: WatchActivity
    var isIndoor = false
    let startedAt: Date
    let title: String
    /// Started on the watch and unknown to the phone until it is finished.
    var isOwnOutdoor = false
    var target: String?
    /// Set when it has to stop: a restart in between then still finishes it at the right time.
    var end: Date?
    /// Stop without saving.
    var isDiscarded = false
}

/// What a strength workout looks like when its recording is saved.
struct WatchRecordingDetails: Equatable {
    var title: String
    var setCount = 0
    var volumeKg: Double = 0
}

/// The sensors and Apple Health. Tests use one without a watch.
@MainActor
protocol WatchRecording: AnyObject {
    /// The measurements of the running recording.
    var live: WatchLive? { get }
    var onLive: () -> Void { get set }
    /// The recording stopped by itself, for example because another app started a workout.
    var onEnded: (WatchRecordingResult) -> Void { get set }

    func start(_ request: WatchRecordingRequest) async throws
    /// After a restart of the app. False when watchOS has no running recording for it any more.
    func recover(_ request: WatchRecordingRequest) async -> Bool
    func setPaused(_ paused: Bool)
    /// Saves one workout in Apple Health and reports it. A saved recording has a `healthUUID`.
    func finish(_ request: WatchRecordingRequest, at end: Date, details: WatchRecordingDetails) async -> WatchRecordingResult
    func discard() async
    /// Takes earlier recordings out of Apple Health.
    func delete(_ recordings: [UUID]) async
}

struct WatchRecordingError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
