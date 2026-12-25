import Foundation

/// A workout in progress, as the server passes it on from the iPhone. Never stored.
struct LiveWorkout: Equatable {
    enum State: String { case running, paused, ended }

    var id: String
    var sport: Sport?
    var state: State
    var startedAt: Date
    /// When the server last heard from the iPhone, on this Mac's clock.
    var receivedAt: Date
    var elapsedSeconds: Double?
    var heartRate: Double?
    var distanceKm: Double?
    var speedMetersPerSecond: Double?
    var powerWatts: Double?
    var cadence: Double?
    /// The route so far: [latitude, longitude].
    var trail: [[Double]] = []
    /// Recent heart rates, oldest first.
    var heartRates: [Double] = []

    /// A report comes every five seconds. After this long without one the connection counts as lost.
    static let lostAfter: TimeInterval = 20

    /// The iPhone has gone quiet while the workout was not ended: the values shown are the last ones received.
    func isLost(now: Date) -> Bool { state != .ended && now.timeIntervalSince(receivedAt) > Self.lostAfter }

    /// Really streaming in right now. Only then may the app say "Live".
    func isLive(now: Date) -> Bool { state != .ended && !isLost(now: now) }

    /// The clock keeps counting between reports, but stands still when paused or when the connection is lost.
    func elapsed(now: Date) -> Double {
        let base = elapsedSeconds ?? max(0, receivedAt.timeIntervalSince(startedAt))
        return state == .running && !isLost(now: now) ? base + max(0, now.timeIntervalSince(receivedAt)) : base
    }

    /// Seconds per km right now, from the speed. nil when standing still or not measured.
    var paceSecondsPerKm: Double? {
        speedMetersPerSecond.flatMap { $0 > 0.3 ? 1000 / $0 : nil }
    }

    var speedKmh: Double? { speedMetersPerSecond.map { $0 * 3.6 } }

    private struct Wire: Decodable {
        var serverTime: String?
        var live: Body?

        struct Body: Decodable {
            var id: String, sport: String, state: String, startedAt: String, receivedAt: String
            var elapsedSeconds: Double?, heartRate: Double?, distanceMeters: Double?, speedMetersPerSecond: Double?
            var powerWatts: Double?, cadence: Double?
            var trail: [[Double]]?, heartRates: [[Double]]?
        }
    }

    /// A readable answer of /mac/live, which may say that nothing is in progress.
    struct Answer {
        var live: LiveWorkout?
        init(_ data: Data, now: Date = Date()) throws { live = try LiveWorkout.decode(data, now: now) }
    }

    /// The answer of /mac/live: nil when nothing is in progress.
    /// The server's clock decides how old the report is, so a Mac clock that is off does not matter.
    static func decode(_ data: Data, now: Date = Date()) throws -> LiveWorkout? {
        let wire = try JSONDecoder().decode(Wire.self, from: data)
        guard let body = wire.live, let state = State(rawValue: body.state),
              let started = ServerDashboard.date(body.startedAt), let received = ServerDashboard.date(body.receivedAt) else { return nil }
        let serverNow = ServerDashboard.date(wire.serverTime) ?? now
        let age = max(0, serverNow.timeIntervalSince(received))
        return LiveWorkout(
            id: body.id, sport: Sport(rawValue: body.sport), state: state,
            startedAt: now.addingTimeInterval(-max(0, serverNow.timeIntervalSince(started))), receivedAt: now.addingTimeInterval(-age),
            elapsedSeconds: body.elapsedSeconds, heartRate: body.heartRate, distanceKm: body.distanceMeters.map { $0 / 1000 },
            speedMetersPerSecond: body.speedMetersPerSecond, powerWatts: body.powerWatts, cadence: body.cadence,
            trail: (body.trail ?? []).filter { $0.count >= 2 }, heartRates: (body.heartRates ?? []).compactMap { $0.count >= 2 ? $0[1] : nil })
    }
}
