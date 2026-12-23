import Foundation

/// Wat er van een sessie naar Apple Gezondheid gaat (hoofdstuk 7), los van HealthKit zelf
/// zodat het te testen is. Dezelfde sessie geeft altijd hetzelfde plan en dezelfde sync-id's.
public struct WorkoutPlan: Equatable, Sendable {
    public struct Piece: Equatable, Sendable {
        public enum Kind: Sendable { case lap, segment }
        public var kind: Kind
        public var start, end: Date
        public var meters: Double
        public var syncID: String
        /// Alleen bij rondes.
        public var source: Lap.Source?
        public var isEstimate: Bool
    }

    public var sport: Sport
    public var sessionKind: String
    public var indoor: Bool
    public var start, end: Date
    public var lapLength: Double?
    public var pieces: [Piece]
    /// Leeg in een hal: dan maken we helemaal geen route aan (KO-21).
    public var route: [LocationSample]
    public var pauses: [ClosedRange<Date>]
    public var syncID: String
    public var routeSyncID: String { syncID + ".route" }
    public var version: Int

    public var distance: Double { pieces.reduce(0) { $0 + $1.meters } }

    /// Tijd in beweging: de duur van de training zonder de pauzes.
    public var activeDuration: Double {
        end.timeIntervalSince(start) - pauses.reduce(0) { $0 + $1.upperBound.timeIntervalSince($1.lowerBound) }
    }

    /// Gemiddelde snelheid in meter per seconde over de tijd in beweging (KO-29). Nil zonder afstand.
    public var averageSpeed: Double? {
        distance > 0 && activeDuration > 0 ? distance / activeDuration : nil
    }

    /// Hoogste snelheid in meter per seconde (KO-29). Buiten uit de GPS-punten, zonder de 2% hoogste
    /// waarden: dat zijn meetsprongen. Zonder route de snelste ronde of het snelste stuk.
    public var maximumSpeed: Double? {
        let measured = route.map(\.speed).filter { $0 >= 0 }.sorted()
        let fromRoute = measured.count >= 20 ? measured[Int(Double(measured.count - 1) * 0.98)] : nil
        let fromPieces = pieces.map { $0.meters / $0.end.timeIntervalSince($0.start) }.max()
        guard let top = fromRoute ?? fromPieces else { return nil }
        return max(top, averageSpeed ?? 0)
    }

    public static func syncID(for id: UUID) -> String { "vitaskate." + id.uuidString.lowercased() }

    /// - Parameter duration: seconden van start tot einde van de training.
    public init(_ a: SessionAnalyzer, duration: Double, version: Int = 1) {
        let h = a.header
        let duration = max(1, duration)
        let id = Self.syncID(for: h.id)
        func date(_ t: Double) -> Date { h.start.addingTimeInterval(min(max(0, t), duration)) }

        sport = h.sport
        sessionKind = h.venue == .tour ? "tour" : "laps"
        indoor = h.venue == .indoor
        start = h.start
        end = date(duration)
        lapLength = h.venue == .tour ? nil : h.lapLength
        syncID = id
        self.version = version
        pauses = a.userPauses.merged.compactMap {
            $0.lowerBound < duration ? date($0.lowerBound)...date($0.upperBound) : nil
        }
        if h.venue == .tour {
            pieces = a.tour.splits.enumerated().map { i, s in
                Piece(kind: .segment, start: date(s.start), end: date(s.end), meters: s.to - s.from,
                      syncID: "\(id).distance.\(i + 1)", source: nil, isEstimate: false)
            }
        } else {
            // Splitsvoorstellen tellen niet mee: alleen de schaatser past rondes aan.
            pieces = a.laps.map {
                Piece(kind: .lap, start: date($0.start), end: date($0.end), meters: h.lapLength,
                      syncID: "\(id).distance.\($0.number)", source: $0.source, isEstimate: $0.isEstimate)
            }
        }
        pieces.removeAll { $0.end <= $0.start || $0.meters <= 0 }
        // Alleen gemeten punten, dus een gat blijft een gat (KO-23).
        route = indoor ? [] : a.locations.filter { $0.accuracy >= 0 && $0.accuracy <= 50 && $0.t >= 0 && $0.t <= duration }
    }
}

/// Stand van het opslaan in Apple Gezondheid per sessie.
public enum HealthState: String, Codable, Sendable {
    /// Bezig, of afgebroken tijdens het opslaan: eerst kijken of hij er al staat.
    case saving
    case saved, failed
    /// Een ander apparaat schrijft deze sessie (KO-14).
    case otherDevice

    /// Alleen het apparaat dat opnam mag schrijven, en nooit als de Watch meedeed.
    public static func mayWrite(state: HealthState?, source: RecordingSource, thisDevice: RecordingSource) -> Bool {
        guard source == thisDevice else { return false }
        switch state {
        case .saved, .otherDevice: return false
        case .saving, .failed, nil: return true
        }
    }
}
