import Foundation
import VitaskateKit
import SkateSimulatie

let usage = """
Gebruik:
  meet analyse <opname.vslog> [--ref <tijden.txt>] [--tikken] [--lengte <m>] [--km <afstand>]
  meet simuleer <uit.vslog> [--buiten | --tour] [--rondes <n>] [--lengte <m>] [--bron iphone]

  --ref     Echte rondetijden, één per regel: 38.21 of 0:38,21
  --tikken  Gebruik de tikken bij de lijn in de opname als echte passages
  --lengte  Andere baanlengte dan in de opname
  --km      Echte afstand van een lang stuk, om de afwijking te berekenen
"""

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
func fmt(_ v: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", v) }
func clock(_ s: Double) -> String { String(format: "%d:%04.1f", Int(s) / 60, s - Double(Int(s) / 60 * 60)) }

var args = Array(CommandLine.arguments.dropFirst())
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i); return true
}
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name) else { return nil }
    guard i + 1 < args.count else { fail("\(name) mist een waarde.") }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}
func number(_ name: String) -> Double? {
    guard let s = option(name) else { return nil }
    guard let v = Double(s.replacingOccurrences(of: ",", with: ".")), v > 0 else { fail("\(name): '\(s)' is geen geldig getal.") }
    return v
}

func readTimes(_ path: String) throws -> [Double] {
    try String(contentsOfFile: path, encoding: .utf8).split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        .map { line in
            let parts = line.replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
            guard !parts.isEmpty, !parts.contains(where: { $0 == nil }) else { fail("Onleesbare tijd: '\(line)'") }
            return parts.reduce(0) { $0 * 60 + $1! }
        }
}

func analyse() throws {
    let refPath = option("--ref"), useMarkers = flag("--tikken")
    let length = number("--lengte"), km = number("--km")
    guard args.count == 1 else { fail(usage) }
    let r = try RecordingFile.read(URL(fileURLWithPath: args[0]))
    let h = r.header
    print("\(h.device) (\(h.source.rawValue)), \(h.sport.rawValue), \(h.venue.rawValue), \(clock(r.duration))")
    print("\(r.motion.count) bewegingsmetingen, \(r.locations.count) GPS-punten, \(r.heartRates.count) hartslagen, \(r.markers.count) tikken")
    if r.end == nil { print("Let op: de opname is niet netjes afgesloten. Alles tot het laatste punt is gebruikt.") }
    let gap = zip(r.motion.dropFirst(), r.motion).map { $0.t - $1.t }.max() ?? 0
    if gap > 1 { print("Let op: langste gat in de bewegingsmetingen is \(fmt(gap)) s.") }
    print("")

    if h.venue == .tour {
        let a = TourAnalysis(r)
        print("Afstand \(fmt(a.distance / 1000, 2)) km (uit snelheid: \(fmt(a.distanceFromSpeed / 1000, 2)) km), waarvan geschat \(fmt(a.estimatedDistance, 0)) m")
        print("Rijtijd \(clock(a.movingTime)) van \(clock(a.totalTime))")
        for s in a.splits { print("  \(fmt(s.from / 1000))-\(fmt(s.to / 1000)) km  \(clock(s.movingTime))  \(fmt(s.averageSpeed * 3.6)) km/u") }
        if let km {
            let e = abs(a.distance / 1000 - km) / km
            print("Afwijking \(fmt(e * 100)) % (norm: hooguit 2 %): \(e <= 0.02 ? "GEHAALD" : "NIET GEHAALD")")
        }
        return
    }

    let d = LapDetector.run(r, config: DetectionConfig(lapLength: length ?? h.lapLength))
    let laps = d.laps
    print(d.line == nil ? "Geteld op bochten (tijden zijn een schatting)" : "Geteld met GPS en bochten")
    if h.venue == .outdoor, d.line == nil { print("Let op: geen bruikbare tik voor de rondelijn, daarom op bochten geteld.") }
    print("\(d.turns.count) bochten, \(laps.count) rondes")
    for l in laps {
        var notes: [String] = []
        if l.startIsUncertain { notes.append("begin onzeker") }
        if l.hasPause { notes.append("pauze \(fmt(l.paused, 0)) s") }
        if let n = l.suggestedSplit { notes.append("mogelijk \(n) rondes") }
        print("  \(String(format: "%3d", l.number))  \(clock(l.duration))  \(notes.joined(separator: ", "))")
    }

    let passages: [Double]
    if let refPath { passages = try readTimes(refPath).reduce(into: [0]) { $0.append($0.last! + $1) } }
    else if useMarkers { passages = r.markers }
    else { return }
    guard passages.count >= 3 else { fail("Te weinig echte tijden om te vergelijken.") }
    let c = Comparison(laps: laps, passages: passages, sameClock: refPath == nil)
    // De norm hangt af van waar je reed, niet van de gebruikte methode.
    let indoor = h.venue == .indoor
    print("""

    Vergelijking met \(c.referenceLaps) echte rondes
      Gemist \(c.missed), te veel \(c.extra): \(fmt(c.countAccuracy * 100)) % goed (norm \(indoor ? 98 : 99) %)
      Mediane afwijking per ronde: \(c.medianError.map { fmt($0, 2) + " s" } ?? "onbekend") (norm \(indoor ? "1,0" : "0,5") s)
      Norm \(c.meetsNorm(indoor: indoor) ? "GEHAALD" : "NIET GEHAALD")
    """)
}

func simulate() throws {
    let phone = option("--bron") == "iphone"
    let tour = flag("--tour"), outdoor = flag("--buiten")
    let laps = number("--rondes"), length = number("--lengte")
    guard args.count == 1 else { fail(usage) }
    let out = URL(fileURLWithPath: args[0])
    // Een verse sessie die net is afgelopen, zodat je hem ook in de app kunt openen.
    func adapt(_ r: inout Recording) {
        r.header.id = UUID()
        r.header.start = Date().addingTimeInterval(-r.duration - 60)
        if phone { r.header.source = .iphone }
    }
    if tour {
        var s = SkateSimulator.tour(kilometers: 12, gpsGap: true)
        adapt(&s.recording)
        try RecordingFile.encode(s.recording).write(to: out)
        print("Echte afstand: \(fmt(s.distance / 1000, 3)) km")
        return
    }
    var s = SkateSimulator()
    s.venue = outdoor ? .outdoor : .indoor
    if let laps { s.laps = Int(laps) }
    if let length { s.lapLength = length }
    var o = s.run()
    adapt(&o.recording)
    try RecordingFile.encode(o.recording).write(to: out)
    let ref = out.deletingPathExtension().appendingPathExtension("txt")
    let times = zip(o.passages.dropFirst(), o.passages).map { fmt($0 - $1, 2) }
    try (times.joined(separator: "\n") + "\n").write(to: ref, atomically: true, encoding: .utf8)
    print("Geschreven: \(out.lastPathComponent) en \(ref.lastPathComponent)")
}

guard !args.isEmpty else { fail(usage) }
do {
    switch args.removeFirst() {
    case "analyse": try analyse()
    case "simuleer": try simulate()
    default: fail(usage)
    }
} catch { fail("Mislukt: \(error.localizedDescription)") }
