import Foundation

/// Rekent een sessie door, meting voor meting. Tijdens het rijden en achteraf loopt precies
/// dezelfde code, dus een opname herberekenen geeft hetzelfde resultaat.
public struct SessionAnalyzer {
    public let header: RecordingHeader
    public private(set) var detector: LapDetector
    public private(set) var locations: [LocationSample] = []
    public private(set) var markers: [Double] = []
    public private(set) var lastTime = 0.0
    private var closedPauses: [ClosedRange<Double>] = []
    private var pausedAt: Double?

    public init(header: RecordingHeader, config: DetectionConfig? = nil) {
        self.header = header
        detector = LapDetector(config: config ?? DetectionConfig(lapLength: header.lapLength),
                               outdoor: header.venue != .indoor)
    }

    /// Geeft een ronde terug zodra die is herkend.
    @discardableResult
    public mutating func add(_ r: Record) -> Lap? {
        lastTime = max(lastTime, r.t)
        switch r {
        case .motion(let s): return header.venue == .tour ? nil : detector.add(s)
        case .location(let s):
            if header.venue != .indoor { locations.append(s) }
            return header.venue == .outdoor ? detector.add(s) : nil
        case .marker(let t): markers.append(t); detector.mark(at: t)
        case .pause(let t): pausedAt = pausedAt ?? t
        case .resume(let t):
            if let p = pausedAt, t >= p { closedPauses.append(p...t) }
            pausedAt = nil
        case .heart, .end: break
        }
        return nil
    }

    public var isPaused: Bool { pausedAt != nil }
    /// Pauzes van de knop.
    public var userPauses: [ClosedRange<Double>] {
        closedPauses + (pausedAt.map { [$0...max($0, lastTime)] } ?? [])
    }
    public var laps: [Lap] { detector.laps(pauses: (userPauses + detector.stillPauses).merged) }
    public var tour: TourAnalysis {
        TourAnalysis(locations: locations, duration: lastTime, userPauses: userPauses, config: detector.config)
    }

    public static func run(_ r: Recording, config: DetectionConfig? = nil) -> SessionAnalyzer {
        var a = SessionAnalyzer(header: r.header, config: config)
        // Alles behalve beweging is klein: sorteer dat en voeg het onderweg in.
        var other: [Record] = r.locations.map { .location($0) } + r.markers.map { .marker($0) }
        other += r.pauses.flatMap { [Record.pause($0.lowerBound), .resume($0.upperBound)] }
        if let e = r.end { other.append(.end(e)) }
        let sorted = other.enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map(\.element)
        var i = 0
        for m in r.motion {
            while i < sorted.count, sorted[i].t <= m.t { a.add(sorted[i]); i += 1 }
            a.add(.motion(m))
        }
        while i < sorted.count { a.add(sorted[i]); i += 1 }
        return a
    }
}

extension Array where Element == ClosedRange<Double> {
    /// Voegt overlappende stukken samen, zodat stilstand tijdens een pauze niet dubbel telt.
    var merged: [ClosedRange<Double>] {
        sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { out, r in
            if let last = out.last, r.lowerBound <= last.upperBound {
                out[out.count - 1] = last.lowerBound...Swift.max(last.upperBound, r.upperBound)
            } else { out.append(r) }
        }
    }
}
