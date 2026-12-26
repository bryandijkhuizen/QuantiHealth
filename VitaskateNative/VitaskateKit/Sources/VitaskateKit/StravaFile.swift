import Foundation

/// Wat er van een sessie naar Strava gaat: punten met tijd, plek en afstand, verdeeld over rondes.
/// Los van het netwerk, zodat het te testen is.
///
/// Buiten zijn de punten gemeten. In een hal is er geen GPS: daar tekenen we de baan op de plek
/// van de ijsbaan en lopen we die af in het tempo van de rondetijden. `isDrawn` zegt welke van de twee.
public struct StravaFile: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        /// Seconden sinds de start.
        public var t: Double
        /// Leeg als de plek onbekend is: dan komt er op Strava geen kaart, wel afstand en rondes.
        public var latitude, longitude: Double?
        public var altitude: Double?
        /// Meter sinds de start.
        public var distance: Double
        public var heartRate: Double?
    }

    public struct Lap: Equatable, Sendable {
        public var start, end: Double
        public var meters: Double
        public init(start: Double, end: Double, meters: Double) { self.start = start; self.end = end; self.meters = meters }
    }

    public var start: Date
    public var duration: Double
    public var points: [Point]
    public var laps: [Lap]
    /// Waar als de route getekend is uit de rondetijden en niet gemeten.
    public var isDrawn: Bool

    public var hasMap: Bool { points.contains { $0.latitude != nil } }
    public var distance: Double { points.last?.distance ?? 0 }

    /// - Parameters:
    ///   - lapDurations: de rondetijden zoals de schaatser ze ziet, als die afwijken van de meting
    ///     (zelf geteld, of een ronde gesplitst). Nil gebruikt de rondes uit het plan.
    ///   - line: de plek van de rondelijn, voor een getekende baan. Nil zoekt een plek in de opname.
    ///   - course: richting van het rechte stuk bij de lijn, in graden vanaf het noorden.
    public init(_ r: Recording, plan: WorkoutPlan, lapDurations: [Double]? = nil,
                line: (latitude: Double, longitude: Double)? = nil, course: Double = 90) {
        start = plan.start
        duration = max(1, plan.end.timeIntervalSince(plan.start))
        laps = Self.laps(plan, durations: lapDurations, duration: duration)

        if plan.route.count >= 2 {
            isDrawn = false
            var total = 0.0
            var previous: LocationSample?
            points = plan.route.map { p in
                if let q = previous { total += Geo.distance(q, p) }
                previous = p
                return Point(t: p.t, latitude: p.latitude, longitude: p.longitude, altitude: p.altitude, distance: total)
            }
        } else {
            isDrawn = true
            let length = plan.lapLength ?? r.header.lapLength
            let place = line ?? Self.roughPlace(r)
            func point(_ t: Double, _ meters: Double) -> Point {
                let c = place.map { Self.oval(meters, lapLength: length, line: $0, course: course) }
                return Point(t: t, latitude: c?.latitude, longitude: c?.longitude, altitude: nil, distance: meters)
            }
            var out = [point(0, 0)]
            var before = 0.0
            for lap in laps {
                let steps = max(2, Int(lap.end - lap.start))
                for k in 0...steps {
                    let f = Double(k) / Double(steps)
                    out.append(point(lap.start + f * (lap.end - lap.start), before + f * lap.meters))
                }
                before += lap.meters
            }
            out.append(point(duration, before))
            points = out
        }

        // Eén punt per seconde is genoeg, en twee punten op hetzelfde tijdstip weigert Strava.
        var seen = -1
        points = points.sorted { $0.t < $1.t }.filter { p in
            let s = Int(p.t.rounded())
            defer { seen = max(seen, s) }
            return s > seen
        }
        var h = r.heartRates.sorted { $0.t < $1.t }[...]
        for i in points.indices {
            while h.count > 1, abs(h[h.startIndex + 1].t - points[i].t) <= abs(h[h.startIndex].t - points[i].t) { h = h.dropFirst() }
            if let first = h.first, abs(first.t - points[i].t) <= 10 { points[i].heartRate = first.bpm }
        }
    }

    static func laps(_ plan: WorkoutPlan, durations: [Double]?, duration: Double) -> [Lap] {
        let measured = plan.pieces.map {
            Lap(start: $0.start.timeIntervalSince(plan.start), end: $0.end.timeIntervalSince(plan.start), meters: $0.meters)
        }
        guard let durations, !durations.isEmpty, durations.count != measured.count, let length = plan.lapLength else { return measured }
        // Zelf geteld of gesplitst: de tijden achter elkaar, vanaf de eerste gemeten ronde.
        var t = measured.first?.start ?? 0
        let total = durations.reduce(0, +)
        let scale = total > duration - t ? (duration - t) / total : 1
        return durations.map { d in
            defer { t += d * scale }
            return Lap(start: t, end: t + d * scale, meters: length)
        }
    }

    /// In een hal bewaart de iPhone af en toe een grove plek. De nauwkeurigste daarvan is goed genoeg
    /// om de baan bij het juiste gebouw te tekenen.
    static func roughPlace(_ r: Recording) -> (latitude: Double, longitude: Double)? {
        r.locations.filter { $0.accuracy >= 0 && $0.accuracy <= 150 }.min { $0.accuracy < $1.accuracy }
            .map { ($0.latitude, $0.longitude) }
    }

    /// De plek na `meters` schaatsen op een baan van twee rechte stukken en twee bochten, linksom,
    /// die bij de rondelijn midden op een recht stuk begint. Een baan van 400 m heeft bochten met een straal van 27 m.
    static func oval(_ meters: Double, lapLength: Double, line: (latitude: Double, longitude: Double),
                     course: Double) -> (latitude: Double, longitude: Double) {
        let radius = lapLength * 27 / 400
        let straight = (lapLength - 2 * .pi * radius) / 2
        var d = meters.truncatingRemainder(dividingBy: lapLength)
        if d < 0 { d += lapLength }
        // x langs het rechte stuk, y naar het midden van de baan. De lijn ligt op (0, 0).
        var x = 0.0, y = 0.0
        if d < straight / 2 {
            x = d
        } else if d < straight / 2 + .pi * radius {
            let a = (d - straight / 2) / radius
            x = straight / 2 + radius * sin(a); y = radius * (1 - cos(a))
        } else if d < straight * 1.5 + .pi * radius {
            x = straight / 2 - (d - straight / 2 - .pi * radius); y = 2 * radius
        } else if d < straight * 1.5 + 2 * .pi * radius {
            let a = (d - straight * 1.5 - .pi * radius) / radius
            x = -straight / 2 - radius * sin(a); y = radius * (1 + cos(a))
        } else {
            x = d - lapLength
        }
        let c = course * .pi / 180
        let east = x * sin(c) - y * cos(c), north = x * cos(c) + y * sin(c)
        return (line.latitude + north / Geo.metersPerDegree,
                line.longitude + east / (Geo.metersPerDegree * cos(line.latitude * .pi / 180)))
    }

    // MARK: TCX

    /// Het bestand zoals Strava het leest: één `Lap` per ronde, met de punten erin.
    public func tcx() -> Data {
        let time = ISO8601DateFormatter()
        func stamp(_ t: Double) -> String { time.string(from: start.addingTimeInterval(t.rounded())) }
        func n(_ v: Double, _ decimals: Int) -> String { String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), v) }

        let parts = laps.isEmpty ? [Lap(start: 0, end: duration, meters: distance)] : laps
        var groups = [[Point]](repeating: [], count: parts.count)
        var i = 0
        for p in points {
            while i < parts.count - 1, p.t >= parts[i].end { i += 1 }
            groups[i].append(p)
        }

        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        s += "<TrainingCenterDatabase xmlns=\"http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2\">\n"
        s += "<Activities><Activity Sport=\"Other\"><Id>\(stamp(0))</Id>\n"
        for (lap, group) in zip(parts, groups) {
            s += "<Lap StartTime=\"\(stamp(lap.start))\"><TotalTimeSeconds>\(n(lap.end - lap.start, 1))</TotalTimeSeconds>"
            s += "<DistanceMeters>\(n(lap.meters, 1))</DistanceMeters><Calories>0</Calories>"
            s += "<Intensity>Active</Intensity><TriggerMethod>Manual</TriggerMethod><Track>\n"
            for p in group {
                s += "<Trackpoint><Time>\(stamp(p.t))</Time>"
                if let lat = p.latitude, let lon = p.longitude {
                    s += "<Position><LatitudeDegrees>\(n(lat, 7))</LatitudeDegrees><LongitudeDegrees>\(n(lon, 7))</LongitudeDegrees></Position>"
                }
                if let a = p.altitude { s += "<AltitudeMeters>\(n(a, 1))</AltitudeMeters>" }
                s += "<DistanceMeters>\(n(p.distance, 1))</DistanceMeters>"
                if let h = p.heartRate { s += "<HeartRateBpm><Value>\(Int(h.rounded()))</Value></HeartRateBpm>" }
                s += "</Trackpoint>\n"
            }
            s += "</Track></Lap>\n"
        }
        s += "</Activity></Activities>\n</TrainingCenterDatabase>\n"
        return Data(s.utf8)
    }
}
