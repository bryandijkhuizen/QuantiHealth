import Foundation

public struct Lap: Equatable, Sendable {
    public enum Source: String, Sendable { case gps, turn }
    public var number: Int
    public var start: Double
    public var end: Double
    public var source: Source
    /// Haltijden zijn een schatting (RO-3).
    public var isEstimate: Bool { source == .turn }
    /// In de hal weten we niet precies wanneer de eerste ronde begon.
    public var startIsUncertain = false
    /// Seconden stilstand in deze ronde.
    public var paused = 0.0
    /// Voorstel, nooit vanzelf toegepast (RO-6).
    public var suggestedSplit: Int?

    public var duration: Double { end - start }
    public var hasPause: Bool { paused > 0 }
}

/// Telt rondes. Voer metingen in op volgorde van tijd; werkt live en achteraf hetzelfde.
public struct LapDetector {
    public let config: DetectionConfig
    public let outdoor: Bool
    /// Buiten: de rondelijn, zodra die bekend is. Tot die tijd tellen we op bochten.
    public private(set) var line: LapLine?
    public private(set) var turns: [Turn] = []
    private var turnLaps: [Lap] = []
    private var lineLaps: [Lap] = []
    private var pendingMark: (t: Double, heading: Double)?
    private var recent: [LocationSample] = []
    private var turnDetector: TurnDetector
    private var still: StillDetector

    // Hal
    private var lapStart: (t: Double, uncertain: Bool)?
    private var direction = 0.0
    private var firstOfPair: Turn?
    private var lastTurn: Turn?
    private var turnIntervals: [Double] = []

    // Buiten
    private var lastLocation: LocationSample?
    private var lastPassage: (t: Double, heading: Double)?
    private var hasMotion = false
    private var courseHeading = 0.0
    private var lastCourse: Double?

    public init(config: DetectionConfig, outdoor: Bool, line: LapLine? = nil) {
        self.config = config
        self.outdoor = outdoor
        self.line = outdoor ? line : nil
        turnDetector = TurnDetector(config: config)
        still = StillDetector(config: config, useLocation: outdoor)
    }

    /// Geeft een ronde terug zodra die is herkend.
    @discardableResult
    public mutating func add(_ s: MotionSample) -> Lap? {
        hasMotion = true
        still.add(s)
        var lap: Lap?
        for turn in turnDetector.add(t: s.t, yawRate: s.yawRate) {
            turns.append(turn)
            if let l = addTurn(turn), line == nil { lap = l }
        }
        return lap
    }

    private mutating func addTurn(_ turn: Turn) -> Lap? {
        let sign = turn.angle > 0 ? 1.0 : -1.0
        // De richting volgt uit de eerste ronde. Een losse bocht de andere kant op telt niet.
        if direction != 0, sign != direction { return nil }
        if direction != 0, missedTurn(before: turn) {
            if firstOfPair != nil {
                // Het einde van deze ronde is gemist. Niets verzinnen: de ronde loopt door en
                // krijgt straks het voorstel om te splitsen. Zo blijven de rondes erna kloppen.
                firstOfPair = turn
                return nil
            }
            // Alleen de tussenbocht is gemist: dit is gewoon het einde van de ronde.
            guard let start = lapStart else { return nil }
            lapStart = (turn.middle, false)
            return append(start: start.t, end: turn.middle, source: .turn, uncertain: start.uncertain)
        }
        guard let first = firstOfPair else {
            firstOfPair = turn
            if lapStart == nil { lapStart = (turn.middle, true) }
            return nil
        }
        guard first.angle * sign > 0 else {
            firstOfPair = turn
            lapStart = (turn.middle, true)
            return nil
        }
        // Twee bochten te kort op elkaar: dezelfde bocht dubbel gezien.
        guard turn.middle - first.middle >= 0.35 * config.minLapTime, let start = lapStart else { return nil }
        guard start.uncertain || turn.middle - start.t >= config.minLapTime else { return nil }
        direction = sign
        firstOfPair = nil
        lapStart = (turn.middle, false)
        return append(start: start.t, end: turn.middle, source: .turn, uncertain: start.uncertain)
    }

    /// Bochten volgen elkaar op een ovaal met ongeveer gelijke tussentijd. Is die ineens
    /// dubbel zo lang, zonder stilstand, dan is er één bocht gemist.
    private mutating func missedTurn(before turn: Turn) -> Bool {
        defer { lastTurn = turn }
        guard let last = lastTurn else { return false }
        let gap = turn.middle - last.middle
        if turnIntervals.count >= 4, let typical = turnIntervals.median,
           !still.pauses.contains(where: { $0.upperBound > last.middle && $0.lowerBound < turn.middle }),
           (1.6...2.4).contains(gap / typical) { return true }
        turnIntervals = turnIntervals.suffix(8) + [gap]
        return false
    }

    @discardableResult
    public mutating func add(_ s: LocationSample) -> Lap? {
        guard outdoor else { return nil }
        still.add(s)
        guard s.accuracy >= 0, s.accuracy <= config.maxLocationError else { return nil }
        if s.course >= 0, s.speed > 1.5 {
            // Koers loopt met de klok mee, onze hoek ertegenin.
            if let last = lastCourse { courseHeading -= Geo.angleDifference(s.course, last) }
            lastCourse = s.course
        }
        defer { lastLocation = s }
        guard let line else {
            findLine(s)
            return nil
        }
        guard let previous = lastLocation, s.t > previous.t, s.t - previous.t <= 15,
              let t = line.crossing(previous, s, halfWidth: config.gateHalfWidth) else { return nil }
                guard let last = lastPassage else {
            lastPassage = (t, heading)
            return nil
        }
        guard t - last.t >= config.minLapTime,
              abs(heading - last.heading) >= config.minTurnBetweenPassages else { return nil }
        lastPassage = (t, heading)
        return append(start: last.t, end: t, source: .gps, uncertain: false)
    }

    private var heading: Double { hasMotion ? turnDetector.heading : courseHeading }

    /// Een tik bij de lijn. Buiten zet de eerste tik de rondelijn (BA-5).
    public mutating func mark(at t: Double) {
        if outdoor, line == nil, pendingMark == nil { pendingMark = (t, heading) }
    }

    private mutating func findLine(_ s: LocationSample) {
        recent.append(s)
        guard let mark = pendingMark else {
            recent = recent.suffix(5)
            return
        }
        if let l = LapLine(at: mark.t, in: recent, maxError: config.maxLocationError) {
            line = l
            lastPassage = mark
            recent = []
        } else if s.t - mark.t > 30 {
            pendingMark = nil               // geen bruikbare GPS rond de tik: volgende tik mag het opnieuw proberen
        }
    }

    private mutating func append(start: Double, end: Double, source: Lap.Source, uncertain: Bool) -> Lap {
        let count = source == .gps ? lineLaps.count : turnLaps.count
        let lap = Lap(number: count + 1, start: start, end: end, source: source, startIsUncertain: uncertain)
        if source == .gps { lineLaps.append(lap) } else { turnLaps.append(lap) }
        return lap
    }

    public var lapCount: Int { line == nil ? turnLaps.count : lineLaps.count }
    public var stillPauses: [ClosedRange<Double>] { still.pauses }
    public var laps: [Lap] { laps(pauses: still.pauses) }

    /// Rondes met pauzemarkering en splitsvoorstellen.
    public func laps(pauses: [ClosedRange<Double>]) -> [Lap] {
        var laps = line == nil ? turnLaps : lineLaps
        for i in laps.indices {
            laps[i].paused = pauses.reduce(0) {
                $0 + max(0, min($1.upperBound, laps[i].end) - max($1.lowerBound, laps[i].start))
            }
        }
        let normal = laps.filter { !$0.hasPause && !$0.startIsUncertain }.map(\.duration)
        if normal.count >= 3, let median = normal.median {
            for i in laps.indices where !laps[i].hasPause && laps[i].duration > config.splitFactor * median {
                laps[i].suggestedSplit = max(2, Int((laps[i].duration / median).rounded()))
            }
        }
        return laps
    }

    /// Verwerkt een hele opname.
    public static func run(_ r: Recording, config: DetectionConfig? = nil) -> LapDetector {
        SessionAnalyzer.run(r, config: config).detector
    }
}

/// Vindt stilstand: buiten met GPS-snelheid, in de hal met de versnelling.
struct StillDetector {
    let config: DetectionConfig
    let useLocation: Bool
    private(set) var closed: [ClosedRange<Double>] = []
    private var since: Double?
    private var last = 0.0
    private var second: Int?
    private var sum = 0.0, count = 0

    init(config: DetectionConfig, useLocation: Bool) { self.config = config; self.useLocation = useLocation }

    var pauses: [ClosedRange<Double>] {
        if let since, last - since >= config.minPause { return closed + [since...last] }
        return closed
    }

    mutating func add(_ s: LocationSample) {
        guard useLocation, s.speed >= 0 else { return }
        update(t: s.t, still: s.speed < config.stillSpeed)
    }

    mutating func add(_ s: MotionSample) {
        guard !useLocation else { return }
        let i = Int(s.t)
        if let current = second, i != current {
            update(t: Double(current), still: (sum / Double(count)).squareRoot() < config.stillAcceleration)
            sum = 0; count = 0
        }
        second = i
        sum += s.acceleration.dot(s.acceleration)
        count += 1
    }

    private mutating func update(t: Double, still: Bool) {
        if still {
            if since == nil { since = t }
        } else if let s = since {
            if t - s >= config.minPause { closed.append(s...t) }
            since = nil
        }
        last = t
    }
}

public extension Array where Element == Double {
    var median: Double? {
        guard !isEmpty else { return nil }
        let s = sorted()
        return count % 2 == 1 ? s[count / 2] : (s[count / 2 - 1] + s[count / 2]) / 2
    }
}
