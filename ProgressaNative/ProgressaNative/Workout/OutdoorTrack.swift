import CoreLocation
import Foundation

enum GPSStrength: Equatable { case none, weak, strong }

/// The measured part of an outdoor workout: time, distance, pace and splits. Everything follows
/// from dates and locations, so it is right after the screen was off and can be tested without GPS.
struct OutdoorTrack {
    struct Pause: Equatable { let start: Date; var end: Date? }
    /// The time over one whole kilometre, without pauses.
    struct Split: Equatable, Identifiable { let kilometer: Int; let seconds: TimeInterval; var id: Int { kilometer } }

    let startedAt: Date
    private(set) var pauses: [Pause] = []
    private(set) var locations: [CLLocation] = []
    private(set) var distanceMeters: Double = 0
    private(set) var splits: [Split] = []
    private(set) var gps: GPSStrength = .none
    /// False for the first location after a pause: the way walked during the pause does not count.
    private var continuesFromLast = false
    private var lastSplitElapsed: TimeInterval = 0

    init(startedAt: Date) { self.startedAt = startedAt }

    var isPaused: Bool { pauses.last.map { $0.end == nil } ?? false }

    func elapsed(at now: Date) -> TimeInterval {
        let paused = pauses.reduce(0) { $0 + max(0, min($1.end ?? now, now).timeIntervalSince($1.start)) }
        return max(0, now.timeIntervalSince(startedAt) - paused)
    }

    mutating func pause(at now: Date) {
        guard !isPaused else { return }
        pauses.append(Pause(start: now))
        continuesFromLast = false
    }

    mutating func resume(at now: Date) {
        guard isPaused else { return }
        pauses[pauses.count - 1].end = now
    }

    mutating func lostSignal() { gps = .none }

    /// Returns false for a location that is not used: too inaccurate, from before the start or during a pause.
    @discardableResult
    mutating func add(_ location: CLLocation) -> Bool {
        guard location.horizontalAccuracy >= 0 else { gps = .none; return false }
        gps = location.horizontalAccuracy <= 15 ? .strong : .weak
        guard location.horizontalAccuracy <= 50, !isPaused, location.timestamp >= startedAt,
              pauses.last?.end.map({ location.timestamp >= $0 }) ?? true else { return false }
        if continuesFromLast, let last = locations.last {
            addLeg(from: last, to: location)
        }
        locations.append(location)
        continuesFromLast = true
        return true
    }

    private mutating func addLeg(from last: CLLocation, to location: CLLocation) {
        let leg = location.distance(from: last)
        guard leg > 0 else { return }
        let before = distanceMeters
        distanceMeters += leg
        let from = elapsed(at: last.timestamp), to = elapsed(at: location.timestamp)
        while distanceMeters >= Double(splits.count + 1) * 1_000 {
            let mark = Double(splits.count + 1) * 1_000
            let atMark = from + (to - from) * (mark - before) / leg
            splits.append(Split(kilometer: splits.count + 1, seconds: atMark - lastSplitElapsed))
            lastSplitElapsed = atMark
        }
    }

    /// The route in pieces, cut at the pauses.
    var segments: [[CLLocation]] {
        var result: [[CLLocation]] = []
        var ends = pauses.compactMap(\.end)[...]
        for location in locations {
            var isNew = result.isEmpty
            while let end = ends.first, location.timestamp >= end { ends.removeFirst(); isNew = true }
            if isNew { result.append([location]) } else { result[result.count - 1].append(location) }
        }
        return result
    }

    /// Average seconds per kilometre; nil until there is a distance worth dividing by.
    func secondsPerKilometer(at now: Date) -> TimeInterval? {
        guard distanceMeters >= 10 else { return nil }
        return elapsed(at: now) / (distanceMeters / 1_000)
    }

    func kilometersPerHour(at now: Date) -> Double? {
        let time = elapsed(at: now)
        guard distanceMeters >= 10, time > 0 else { return nil }
        return distanceMeters / time * 3.6
    }

    static func paceText(_ seconds: TimeInterval?) -> String {
        // Slower than an hour per kilometre is standing still, not a pace.
        guard let seconds, seconds.isFinite, seconds > 0, seconds < 3_600 else { return "–" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func timeText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds)), hours = total / 3_600, minutes = total % 3_600 / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%02d:%02d", minutes, rest)
    }
}

/// A finished outdoor workout, ready to be saved.
struct OutdoorRecording {
    let activity: RecordingActivity
    let track: OutdoorTrack
    let end: Date
    var activeSeconds: TimeInterval { track.elapsed(at: end) }
}
