import Foundation

enum Geo {
    static let metersPerDegree = 6_371_000 * Double.pi / 180

    /// Oost en noord in meter ten opzichte van een punt. Nauwkeurig genoeg tot enkele kilometers.
    static func offset(from o: (lat: Double, lon: Double), to p: LocationSample) -> (x: Double, y: Double) {
        ((p.longitude - o.lon) * metersPerDegree * cos(o.lat * .pi / 180), (p.latitude - o.lat) * metersPerDegree)
    }
    static func distance(_ a: LocationSample, _ b: LocationSample) -> Double {
        let d = offset(from: ((a.latitude + b.latitude) / 2, a.longitude), to: b)
        return hypot(d.x, b.latitude * metersPerDegree - a.latitude * metersPerDegree)
    }
    /// Kortste verschil in graden, tussen -180 en 180.
    static func angleDifference(_ a: Double, _ b: Double) -> Double {
        (a - b).remainder(dividingBy: 360)
    }
}

/// Een rondelijn: een punt en de richting waarin je hem passeert (BA-2).
public struct LapLine: Codable, Equatable, Sendable {
    public var latitude, longitude: Double
    /// Graden vanaf het noorden, met de klok mee.
    public var course: Double

    public init(latitude: Double, longitude: Double, course: Double) {
        self.latitude = latitude; self.longitude = longitude; self.course = course
    }

    /// Zet de lijn waar je op tijdstip `t` was.
    public init?(at t: Double, in locations: [LocationSample], maxError: Double = 25) {
        let good = locations.filter { $0.accuracy >= 0 && $0.accuracy <= maxError }
        guard let i = good.firstIndex(where: { $0.t >= t }), i > 0, good[i].t - good[i - 1].t < 5 else { return nil }
        let a = good[i - 1], b = good[i]
        let k = (t - a.t) / (b.t - a.t)
        // Richting over een langer stuk, want bij een start uit stilstand is die van één punt onzeker.
        guard let far = good[i...].first(where: { Geo.distance(a, $0) > 15 }) else { return nil }
        let d = Geo.offset(from: (a.latitude, a.longitude), to: far)
        let course = atan2(d.x, d.y) * 180 / .pi
        self.init(latitude: a.latitude + k * (b.latitude - a.latitude),
                  longitude: a.longitude + k * (b.longitude - a.longitude),
                  course: course < 0 ? course + 360 : course)
    }

    /// Tijdstip waarop het stuk tussen twee punten de lijn in de juiste richting kruist.
    func crossing(_ a: LocationSample, _ b: LocationSample, halfWidth: Double) -> Double? {
        let r = course * .pi / 180
        func local(_ p: LocationSample) -> (along: Double, across: Double) {
            let d = Geo.offset(from: (latitude, longitude), to: p)
            return (d.x * sin(r) + d.y * cos(r), d.x * cos(r) - d.y * sin(r))
        }
        let p = local(a), q = local(b)
        guard p.along < 0, q.along >= 0 else { return nil }
        let k = -p.along / (q.along - p.along)
        guard abs(p.across + k * (q.across - p.across)) <= halfWidth else { return nil }
        return a.t + k * (b.t - a.t)
    }
}
