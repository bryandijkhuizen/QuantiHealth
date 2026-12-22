import Foundation
import VitaskateKit

/// Schrijft metingen weg en telt mee, op één eigen wachtrij.
final class Engine: @unchecked Sendable {
    struct Snapshot {
        var laps = 0
        var lastLap: Double?
        var previousLap: Double?
        var lapStart: Double?
        var hasLine = false
        var distance = 0.0
        var speed: Double?
        var lastLocation: Double?
        var writeError: String?
    }

    let header: RecordingHeader
    let url: URL
    private let writer: RecordingWriter
    private var analyzer: SessionAnalyzer
    private let queue = DispatchQueue(label: "vitaskate.engine", qos: .userInitiated)
    var onLap: (@Sendable (Lap) -> Void)?

    init(new header: RecordingHeader) throws {
        self.header = header
        url = SessionStore.newURL(for: header)
        writer = try RecordingWriter(url: url, header: header)
        analyzer = SessionAnalyzer(header: header)
    }

    /// Verder met een afgebroken sessie: speel af wat er al was.
    init(continuing url: URL) throws {
        self.url = url
        header = try RecordingFile.readHeader(url)
        writer = try RecordingWriter(continuing: url)
        var a = SessionAnalyzer(header: header)
        try RecordingFile.replay(url) { a.add($0) }
        analyzer = a
    }

    func add(_ r: Record) {
        queue.async { [self] in
            writer.append(r)
            if let lap = analyzer.add(r) { onLap?(lap) }
        }
    }

    var lastTime: Double { queue.sync { analyzer.lastTime } }
    var isPaused: Bool { queue.sync { analyzer.isPaused } }

    func snapshot() -> Snapshot {
        queue.sync {
            var s = Snapshot()
            if header.venue == .tour {
                s.distance = analyzer.tour.distance
            } else {
                let laps = analyzer.laps
                s.laps = laps.count
                s.lastLap = laps.last?.duration
                s.previousLap = laps.dropLast().last?.duration
                s.lapStart = laps.last?.end
                s.distance = Double(laps.count) * header.lapLength
            }
            s.hasLine = analyzer.detector.line != nil
            s.speed = analyzer.locations.last.flatMap { $0.speed >= 0 ? $0.speed : nil }
            s.lastLocation = analyzer.locations.last?.t
            s.writeError = writer.error?.localizedDescription
            return s
        }
    }

    /// Sluit het bestand af en maakt het plan voor Apple Gezondheid.
    func close(at t: Double) -> WorkoutPlan {
        queue.sync {
            if analyzer.isPaused { writer.append(.resume(t)) }
            writer.close(at: t)
            analyzer.add(.end(t))
            return WorkoutPlan(analyzer, duration: t)
        }
    }
}
