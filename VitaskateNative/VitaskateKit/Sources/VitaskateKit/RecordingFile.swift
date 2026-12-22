import Foundation

/// Logbestand (.vslog): platte tekst, één meting per regel, alleen achteraan aanvullen.
/// Stopt de app halverwege, dan is alles tot de laatste volledige regel leesbaar (RIJ-5).
///
///     #VITASKATE {json}
///     M,t,rx,ry,rz,gx,gy,gz,ax,ay,az      beweging (rad/s, g, g)
///     L,t,lat,lon,acc,snelheid,koers,hoogte
///     H,t,bpm
///     T,t                                 tik bij de rondelijn
///     P,t   R,t                           pauze en hervatten
///     E,t                                 einde
public enum RecordingFile {
    public static let fileExtension = "vslog"
    static let magic = "#VITASKATE "

    public enum ReadError: LocalizedError {
        case noHeader
        public var errorDescription: String? { "Dit is geen leesbaar Vitaskate-logbestand." }
    }

    public static func headerLine(_ h: RecordingHeader) throws -> String {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return magic + String(decoding: try e.encode(h), as: UTF8.self) + "\n"
    }

    private static func f(_ v: Double, _ decimals: Int) -> String {
        String(format: "%.\(decimals)f", v.isFinite ? v : 0)
    }

    public static func line(_ s: MotionSample) -> String {
        let v = [s.rotation, s.gravity, s.acceleration].flatMap { [$0.x, $0.y, $0.z] }
        return "M,\(f(s.t, 3))," + v.map { f($0, 4) }.joined(separator: ",") + "\n"
    }
    public static func line(_ s: LocationSample) -> String {
        "L,\(f(s.t, 3)),\(f(s.latitude, 7)),\(f(s.longitude, 7)),\(f(s.accuracy, 1)),\(f(s.speed, 2)),\(f(s.course, 1)),\(f(s.altitude, 1))\n"
    }

    /// Leest alleen de eerste regel, voor een snelle lijst.
    public static func readHeader(_ url: URL) throws -> RecordingHeader {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        return try parseHeader(try h.read(upToCount: 4096) ?? Data())
    }

    static func parseHeader(_ data: Data) throws -> RecordingHeader {
        let prefix = Data(magic.utf8)
        guard data.starts(with: prefix), let nl = data.firstIndex(of: 10) else { throw ReadError.noHeader }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try d.decode(RecordingHeader.self, from: data[(data.startIndex + prefix.count)..<nl])
    }

    public static func line(_ r: Record) -> String {
        switch r {
        case .motion(let s): return line(s)
        case .location(let s): return line(s)
        case .heart(let t, let bpm): return "H,\(f(t, 3)),\(f(bpm, 0))\n"
        case .marker(let t): return "T,\(f(t, 3))\n"
        case .pause(let t): return "P,\(f(t, 3))\n"
        case .resume(let t): return "R,\(f(t, 3))\n"
        case .end(let t): return "E,\(f(t, 3))\n"
        }
    }

    public static func read(_ url: URL) throws -> Recording {
        try parse(try Data(contentsOf: url, options: .mappedIfSafe))
    }

    public static func parse(_ data: Data) throws -> Recording {
        var r = Recording(header: try parseHeader(data))
        var pausedAt: Double?
        forEach(in: data) { record in
            switch record {
            case .motion(let s): r.motion.append(s)
            case .location(let s): r.locations.append(s)
            case .heart(let t, let bpm): r.heartRates.append((t, bpm))
            case .marker(let t): r.markers.append(t)
            case .pause(let t): pausedAt = pausedAt ?? t
            case .resume(let t): if let p = pausedAt, t >= p { r.pauses.append(p...t) }; pausedAt = nil
            case .end(let t): r.end = t
            }
        }
        if let p = pausedAt { r.pauses.append(p...max(p, r.duration)) }
        return r
    }

    /// Loopt regel voor regel door een bestand, zonder alles in het geheugen te zetten.
    public static func replay(_ url: URL, _ body: (Record) -> Void) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        _ = try parseHeader(data)
        forEach(in: data, body)
    }

    private static func forEach(in data: Data, _ body: (Record) -> Void) {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            // Een laatste regel zonder regeleinde is half geschreven: niet gebruiken.
            // Elke regel die we lezen eindigt dus op een regeleinde, en daar stopt strtod.
            guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self),
                  let last = raw.lastIndex(of: 10) else { return }
            var p = base
            let stop = base + last
            var v = [Double](repeating: 0, count: 10)
            while p < stop {
                let kind = UInt8(bitPattern: p.pointee)
                var n = 0
                var q = p + 1
                while q.pointee == 44, n < 10, q[1] != 10 {
                    var e: UnsafeMutablePointer<CChar>?
                    let value = strtod(q + 1, &e)
                    guard let e, UnsafePointer(e) != q + 1 else { break }
                    v[n] = value; n += 1; q = UnsafePointer(e)
                }
                if q.pointee == 10 {
                    switch (kind, n) {
                    case (UInt8(ascii: "M"), 10):
                        body(.motion(.init(t: v[0], rotation: .init(v[1], v[2], v[3]),
                                           gravity: .init(v[4], v[5], v[6]), acceleration: .init(v[7], v[8], v[9]))))
                    case (UInt8(ascii: "L"), 7):
                        body(.location(.init(t: v[0], latitude: v[1], longitude: v[2], accuracy: v[3],
                                             speed: v[4], course: v[5], altitude: v[6])))
                    case (UInt8(ascii: "H"), 2): body(.heart(t: v[0], bpm: v[1]))
                    case (UInt8(ascii: "T"), 1): body(.marker(v[0]))
                    case (UInt8(ascii: "P"), 1): body(.pause(v[0]))
                    case (UInt8(ascii: "R"), 1): body(.resume(v[0]))
                    case (UInt8(ascii: "E"), 1): body(.end(v[0]))
                    default: break
                    }
                }
                while p < stop, p.pointee != 10 { p += 1 }
                p += 1
            }
        }
    }

    public static func encode(_ r: Recording) throws -> Data {
        var s = try headerLine(r.header)
        for m in r.motion { s += line(m) }
        for l in r.locations { s += line(l) }
        for h in r.heartRates { s += line(.heart(t: h.t, bpm: h.bpm)) }
        for t in r.markers { s += line(.marker(t)) }
        for p in r.pauses { s += line(.pause(p.lowerBound)) + line(.resume(p.upperBound)) }
        if let e = r.end { s += line(.end(e)) }
        return Data(s.utf8)
    }
}

/// Schrijft tijdens de opname en zet elke 5 seconden alles op schijf.
/// Mag vanaf elke thread worden aangeroepen.
public final class RecordingWriter: @unchecked Sendable {
    public let url: URL
    private let handle: FileHandle
    private let queue = DispatchQueue(label: "vitaskate.writer")
    private var buffer = Data()
    private var lastFlush = Date()
    private var closed = false
    private var failure: Error?
    private let flushInterval: TimeInterval

    public init(url: URL, header: RecordingHeader, flushInterval: TimeInterval = 5) throws {
        self.url = url
        self.flushInterval = flushInterval
        try Data(RecordingFile.headerLine(header).utf8).write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    /// Gaat verder in een bestand van een afgebroken sessie. Een half geschreven regel vervalt.
    public init(continuing url: URL, flushInterval: TimeInterval = 5) throws {
        self.url = url
        self.flushInterval = flushInterval
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let last = data.lastIndex(of: 10) else { throw RecordingFile.ReadError.noHeader }
        let length = UInt64(last - data.startIndex + 1)
        handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: length)
        try handle.seekToEnd()
    }

    public func append(_ record: Record) { append(RecordingFile.line(record)) }

    public func append(_ line: String) {
        queue.async { [self] in
            guard !closed else { return }
            buffer.append(contentsOf: line.utf8)
            if Date().timeIntervalSince(lastFlush) >= flushInterval { flush() }
        }
    }

    private func flush() {
        lastFlush = Date()
        do {
            try handle.write(contentsOf: buffer)
            try handle.synchronize()
            buffer.removeAll(keepingCapacity: true)
        } catch { failure = error }
    }

    /// Fout bij het schrijven, bijvoorbeeld omdat de opslag vol is.
    public var error: Error? { queue.sync { failure } }

    public func close(at t: Double) {
        queue.sync {
            guard !closed else { return }
            buffer.append(contentsOf: RecordingFile.line(.end(t)).utf8)
            flush()
            closed = true
            try? handle.close()
        }
    }
}
