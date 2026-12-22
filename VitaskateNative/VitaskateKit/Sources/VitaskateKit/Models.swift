import Foundation

public enum Sport: String, Codable, CaseIterable, Sendable { case ice, inline }
public enum Venue: String, Codable, CaseIterable, Sendable { case indoor, outdoor, tour }
public enum RecordingSource: String, Codable, Sendable { case watch, iphone, simulation }

/// Eerste regel van elk logbestand.
public struct RecordingHeader: Codable, Equatable, Sendable {
    public var version = 1
    public var id: UUID
    public var start: Date
    public var sport: Sport
    public var venue: Venue
    /// Meter. Niet van toepassing bij een lang stuk.
    public var lapLength: Double
    public var source: RecordingSource
    public var device: String

    public init(id: UUID = UUID(), start: Date = Date(), sport: Sport, venue: Venue,
                lapLength: Double, source: RecordingSource, device: String) {
        self.id = id; self.start = start; self.sport = sport; self.venue = venue
        self.lapLength = lapLength; self.source = source; self.device = device
    }
}

public struct Vector3: Equatable, Sendable {
    public var x, y, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public func dot(_ o: Vector3) -> Double { x * o.x + y * o.y + z * o.z }
    public var length: Double { dot(self).squareRoot() }
}

/// Alle tijden `t` zijn seconden sinds de start van de opname.
public struct MotionSample: Equatable, Sendable {
    public var t: Double
    /// rad/s, in het assenstelsel van het toestel
    public var rotation: Vector3
    /// g, wijst naar beneden
    public var gravity: Vector3
    /// g, zonder zwaartekracht
    public var acceleration: Vector3

    public init(t: Double, rotation: Vector3, gravity: Vector3, acceleration: Vector3) {
        self.t = t; self.rotation = rotation; self.gravity = gravity; self.acceleration = acceleration
    }

    /// Draaisnelheid om de verticale as in graden/s. Positief is linksom.
    /// Gebruikt geen kompas: dat is in een hal met veel staal onbetrouwbaar.
    public var yawRate: Double {
        let g = gravity.length
        guard g > 0.1 else { return 0 }
        return -rotation.dot(gravity) / g * 180 / .pi
    }
}

public struct LocationSample: Equatable, Sendable {
    public var t: Double
    public var latitude, longitude: Double
    /// meter; negatief is ongeldig
    public var accuracy: Double
    /// m/s; negatief is onbekend
    public var speed: Double
    /// graden vanaf het noorden, met de klok mee; negatief is onbekend
    public var course: Double
    public var altitude: Double

    public init(t: Double, latitude: Double, longitude: Double, accuracy: Double,
                speed: Double, course: Double, altitude: Double) {
        self.t = t; self.latitude = latitude; self.longitude = longitude
        self.accuracy = accuracy; self.speed = speed; self.course = course; self.altitude = altitude
    }
}

/// Eén regel uit een opname.
public enum Record: Equatable, Sendable {
    case motion(MotionSample), location(LocationSample), heart(t: Double, bpm: Double)
    case marker(Double), pause(Double), resume(Double), end(Double)

    public var t: Double {
        switch self {
        case .motion(let s): return s.t
        case .location(let s): return s.t
        case .heart(let t, _), .marker(let t), .pause(let t), .resume(let t), .end(let t): return t
        }
    }
}

public struct Recording: Equatable, Sendable {
    public var header: RecordingHeader
    public var motion: [MotionSample] = []
    public var locations: [LocationSample] = []
    public var heartRates: [(t: Double, bpm: Double)] = []
    /// Tikken bij de rondelijn.
    public var markers: [Double] = []
    /// Pauzes die de schaatser zelf aanzette.
    public var pauses: [ClosedRange<Double>] = []
    /// Leeg als de app stopte voordat de opname netjes was afgesloten.
    public var end: Double?

    public init(header: RecordingHeader) { self.header = header }

    public var duration: Double {
        end ?? max(motion.last?.t ?? 0, locations.last?.t ?? 0, markers.last ?? 0, heartRates.last?.t ?? 0)
    }

    public static func == (a: Recording, b: Recording) -> Bool {
        a.header == b.header && a.motion == b.motion && a.locations == b.locations
            && a.markers == b.markers && a.pauses == b.pauses && a.end == b.end
            && a.heartRates.elementsEqual(b.heartRates, by: ==)
    }
}
