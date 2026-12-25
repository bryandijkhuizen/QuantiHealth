import Foundation

/// What was measured along one workout: heart rate over time and the route.
/// It comes from the server per workout, only when the workout is opened.
struct WorkoutDetail: Equatable {
    struct Beat: Equatable {
        /// Seconds after the start.
        var second: Double
        var bpm: Double
    }

    struct RoutePoint: Equatable {
        var latitude: Double
        var longitude: Double
        var altitude: Double?
    }

    var heartRate: [Beat] = []
    var route: [RoutePoint] = []
    /// Invented for the sample log: drawn without a map.
    var isSample = false

    private struct Wire: Decodable {
        var heartRate: [[Double]]?
        var route: [[Double?]]?
    }

    /// {"heartRate": [[seconds, bpm]], "route": [[latitude, longitude, altitude or null]]}
    static func decode(_ data: Data) throws -> WorkoutDetail {
        let wire = try JSONDecoder().decode(Wire.self, from: data)
        return WorkoutDetail(
            heartRate: (wire.heartRate ?? []).compactMap { $0.count >= 2 ? Beat(second: $0[0], bpm: $0[1]) : nil },
            route: (wire.route ?? []).compactMap { p in
                guard p.count >= 2, let lat = p[0], let lon = p[1] else { return nil }
                return RoutePoint(latitude: lat, longitude: lon, altitude: p.count > 2 ? p[2] : nil)
            })
    }

    /// A made-up loop and heart rate for a run of the sample log. The same run always gives the same result.
    static func sample(for run: DashWorkout) -> WorkoutDetail {
        let seed = Double(run.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 1000 }) / 1000 + Double(run.day % 7)
        let n = 240
        let beats: [Beat] = run.heartRate.map { average in
            (0...n).map { i in
                let t = Double(i) / Double(n)
                let warmUp = -14 * max(0, 1 - t * 8)
                return Beat(second: t * run.seconds, bpm: average + warmUp + 5 * sin(t * 9 + seed) + 6 * (t - 0.5))
            }
        } ?? []
        let route = (0...n).map { i -> RoutePoint in
            let a = Double(i) / Double(n) * 2 * .pi
            let r = 1 + 0.22 * sin(3 * a + seed) + 0.1 * cos(5 * a)
            return RoutePoint(latitude: 0.004 * r * sin(a), longitude: 0.007 * r * cos(a) - 0.007, altitude: 6 + 5 * sin(a * 2 + seed) + 2 * cos(a * 5))
        }
        return WorkoutDetail(heartRate: beats, route: route, isSample: true)
    }
}

/// One kilometre of a run, or the part that was left after the last full one.
struct KmSegment: Identifiable, Equatable {
    var label: String
    var startKm: Double
    var endKm: Double
    var seconds: Double
    var paceSecondsPerKm: Double
    var heartRate: Double?
    /// Metres up (positive) or down between the start and the end of this part.
    var heightChange: Double?

    var id: Double { startKm }
}

enum RunDetail {
    // MARK: Along the run

    /// Kilometre marks against time, from the splits: [(km, seconds after the start)].
    /// Splits count moving time, so after a pause this runs ahead of the clock.
    static func marks(_ run: DashWorkout) -> [(km: Double, second: Double)] {
        var out: [(Double, Double)] = [(0, 0)], t = 0.0
        for (i, split) in (run.kmSplits ?? []).enumerated() {
            t += split
            out.append((Double(i + 1), t))
        }
        if let total = run.distanceKm, total > out.last!.0 + 0.05, run.seconds > t { out.append((total, run.seconds)) }
        return out
    }

    static func km(atSecond second: Double, marks: [(km: Double, second: Double)]) -> Double {
        guard let last = marks.last, second < last.second else { return marks.last?.km ?? 0 }
        for i in 1..<marks.count where second <= marks[i].second {
            let a = marks[i - 1], b = marks[i]
            return b.second > a.second ? a.km + (b.km - a.km) * (second - a.second) / (b.second - a.second) : a.km
        }
        return last.km
    }

    /// Height along the route: [(km, metres)]. The route's own length is scaled to the run's distance.
    static func heights(_ run: DashWorkout, _ detail: WorkoutDetail) -> [(km: Double, meters: Double)] {
        let points = detail.route.filter { $0.altitude != nil }
        guard points.count > 1, let total = run.distanceKm, total > 0 else { return [] }
        var along = [0.0]
        for i in 1..<points.count { along.append(along[i - 1] + distance(points[i - 1], points[i])) }
        guard let length = along.last, length > 0 else { return [] }
        return zip(along, points).map { ($0 / length * total, $1.altitude!) }
    }

    /// Metres between two points on the ground.
    static func distance(_ a: WorkoutDetail.RoutePoint, _ b: WorkoutDetail.RoutePoint) -> Double {
        let rad = Double.pi / 180, dLat = (b.latitude - a.latitude) * rad, dLon = (b.longitude - a.longitude) * rad
        let h = pow(sin(dLat / 2), 2) + cos(a.latitude * rad) * cos(b.latitude * rad) * pow(sin(dLon / 2), 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(h)))
    }

    private static func value(at x: Double, in series: [(Double, Double)]) -> Double? {
        guard let first = series.first, let last = series.last, x >= first.0 - 1e-9, x <= last.0 + 1e-9 else { return nil }
        for i in 1..<max(series.count, 1) where x <= series[i].0 {
            let a = series[i - 1], b = series[i]
            return b.0 > a.0 ? a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0) : a.1
        }
        return last.1
    }

    /// Pace, heart rate and height per kilometre. Without detail only the pace is known.
    static func segments(_ run: DashWorkout, _ detail: WorkoutDetail?) -> [KmSegment] {
        let marks = marks(run)
        guard marks.count > 1 else { return [] }
        let beats = (detail?.heartRate ?? []).map { (km(atSecond: $0.second, marks: marks), $0.bpm) }
        let heights = detail.map { self.heights(run, $0).map { ($0.km, $0.meters) } } ?? []
        return (1..<marks.count).compactMap { i in
            let a = marks[i - 1], b = marks[i], length = b.km - a.km, seconds = b.second - a.second
            guard length > 0, seconds > 0 else { return nil }
            let inside = beats.filter { $0.0 >= a.km && $0.0 <= b.km }.map(\.1)
            let up = value(at: b.km, in: heights), down = value(at: a.km, in: heights)
            return KmSegment(label: length > 0.999 ? String(i) : Fmt.num(b.km, 2), startKm: a.km, endKm: b.km, seconds: seconds,
                             paceSecondsPerKm: seconds / length, heartRate: Stats.mean(inside),
                             heightChange: up != nil && down != nil ? up! - down! : nil)
        }
    }

    // MARK: Compared with similar runs

    /// Earlier runs of the same kind within 15% of this distance, newest first, at most six.
    static func similar(_ run: DashWorkout, in log: [DashWorkout]) -> [DashWorkout] {
        guard let km = run.distanceKm, km > 0, let kind = run.runKind else { return [] }
        return Array(log.filter { other in
            guard other.sport == .running, other.runKind == kind, other.id != run.id, let d = other.distanceKm else { return false }
            let earlier = other.day < run.day || (other.day == run.day && other.startMinute < run.startMinute)
            return earlier && abs(d / km - 1) <= 0.15
        }.sorted(by: DashWorkout.newestFirst).prefix(6))
    }

    /// One sentence on how this run compares. With fewer than three similar runs it says so instead.
    static func comparison(_ run: DashWorkout, similar: [DashWorkout]) -> String? {
        guard !similar.isEmpty, let pace = run.paceSecondsPerKm, let usual = Stats.pace(similar) else { return nil }
        guard similar.count >= 3 else { return "Not enough data yet for a comparison." }
        let diff = Fmt.roundInt(usual) - Fmt.roundInt(pace)
        let speed = abs(diff) < 3 ? "about as fast as" : "\(Fmt.mmss(Double(abs(diff)))) /km \(diff > 0 ? "faster" : "slower") than"
        let kind = switch run.runKind { case .easy: "easy"; case .long: "long"; case .quality: "tempo or interval"; case .race: "race"; case nil: "" }
        let distances = similar.compactMap(\.distanceKm)
        var text = "This run was \(speed) the average of \(similar.count) earlier \(kind) runs between \(Fmt.num(distances.min() ?? 0, 1)) and \(Fmt.num(distances.max() ?? 0, 1)) km"
        if let hr = run.heartRate, let usualHr = Stats.heartRate(similar) {
            let d = Fmt.roundInt(hr) - Fmt.roundInt(usualHr)
            text += abs(d) < 2 ? ", at about the same heart rate." : ", at a \(abs(d)) bpm \(d < 0 ? "lower" : "higher") heart rate."
        } else {
            text += ". Heart rate was not recorded."
        }
        return text
    }
}
