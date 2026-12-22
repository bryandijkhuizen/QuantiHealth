import Foundation

public struct Split: Equatable, Sendable {
    public var from, to: Double          // meter
    public var movingTime: Double        // seconden
    /// Tijdstippen in de opname, inclusief eventuele stops.
    public var start, end: Double
    public var averageSpeed: Double { movingTime > 0 ? (to - from) / movingTime : 0 }
}

/// Lang stuk: afstand, rijtijd en tussentijden (LS-1 t/m LS-3).
public struct TourAnalysis: Sendable {
    public var distance = 0.0
    /// Zelfde rit, maar berekend uit de snelheid. Ter vergelijking in de meetproef.
    public var distanceFromSpeed = 0.0
    /// Deel van `distance` dat hemelsbreed is ingevuld omdat GPS weg was (FO-4).
    public var estimatedDistance = 0.0
    public var totalTime = 0.0
    public var movingTime = 0.0
    public var splits: [Split] = []

    public init(_ r: Recording, splitLength: Double = 5000) {
        self.init(locations: r.locations, duration: r.duration, userPauses: r.pauses, splitLength: splitLength)
    }

    public init(locations: [LocationSample], duration: Double, userPauses: [ClosedRange<Double>] = [],
                splitLength: Double = 5000, config: DetectionConfig = .init(lapLength: 400), gapLimit: Double = 15) {
        totalTime = duration
        let p = locations.filter { $0.accuracy >= 0 && $0.accuracy <= config.maxLocationError }
        var still = StillDetector(config: config, useLocation: true)
        p.forEach { still.add($0) }
        let pauses = (still.pauses + userPauses).merged
        var splitBegan = p.first?.t ?? 0

        var splitStart = 0.0, splitTime = 0.0
        for (a, b) in zip(p, p.dropFirst()) where b.t > a.t {
            let dt = b.t - a.t
            // Alleen echte pauzes: één traag punt hoort gewoon bij het rijden.
            // Een pauze begint tussen twee punten in, dus kijk naar het midden.
            if pauses.contains(where: { $0.contains((a.t + b.t) / 2) }) { continue }
            let d = Geo.distance(a, b)
            if dt > gapLimit { estimatedDistance += d }
            distanceFromSpeed += (a.speed >= 0 && b.speed >= 0 && dt <= gapLimit) ? (a.speed + b.speed) / 2 * dt : d
            var left = d, time = dt
            while splitLength > 0, distance + left >= splitStart + splitLength {
                let part = splitStart + splitLength - distance
                let partTime = left > 0 ? time * part / left : 0
                let now = b.t - time + partTime
                splits.append(Split(from: splitStart, to: splitStart + splitLength, movingTime: splitTime + partTime,
                                    start: splitBegan, end: now))
                splitBegan = now
                movingTime += partTime
                distance += part; left -= part; time -= partTime
                splitStart += splitLength; splitTime = 0
            }
            distance += left; splitTime += time; movingTime += time
        }
        if distance > splitStart { splits.append(Split(from: splitStart, to: distance, movingTime: splitTime,
                                                         start: splitBegan, end: p.last?.t ?? splitBegan)) }
    }
}
