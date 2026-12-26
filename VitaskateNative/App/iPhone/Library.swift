import CryptoKit
import Foundation
import VitaskateKit

/// Wat de schermen van één sessie nodig hebben. Berekend uit de ruwe meting en daarna onthouden.
struct SessionSummary: Codable, Identifiable, Equatable {
    struct LapInfo: Codable, Equatable {
        var duration: Double
        var isEstimate: Bool
        var startIsUncertain: Bool
        var hasPause: Bool
        var suggestedSplit: Int?
    }
    struct SplitInfo: Codable, Equatable {
        var from, to, movingTime: Double
    }

    var id: UUID
    var file: String
    var size: Int
    var start: Date
    var sport: Sport
    var venue: Venue
    var source: RecordingSource
    var lapLength: Double
    var duration: Double
    var movingTime: Double
    var distance: Double
    /// Deel van de afstand dat geschat is (gps weg).
    var estimated: Double
    var laps: [LapInfo]
    var splits: [SplitInfo]
    /// Route, uitgedund tot hooguit 400 punten: breedte en lengte.
    var route: [[Double]]
    var hadLine: Bool
    /// Snelheid in km/u, in hooguit 25 gelijke stukken van de sessie. Alleen bij een lang stuk.
    var speeds: [Double] = []
    /// Zelf opgegeven aantal rondes, als de app er geen vond.
    var manualLaps: Int?
    /// Waar als deze sessie alleen als kopie uit het account op dit toestel staat: de ruwe meting is er dan niet (PR-9).
    var cloudOnly: Bool?

    var isCopy: Bool { cloudOnly == true }
    /// De sleutel waaronder de sessie in het account staat.
    var syncID: String { id.uuidString.lowercased() }
    /// Verandert zodra er iets aan de sessie verandert dat het account moet weten, zoals een verbeterde ronde.
    var revision: String {
        var plain = self
        plain.file = ""; plain.size = 0; plain.cloudOnly = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(plain)) ?? Data()
        return SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    var url: URL { SessionStore.folder.appending(path: file) }
    var isTour: Bool { venue == .tour }
    var lapTimes: [Double] { laps.map(\.duration) }
    var bestLap: Double? { laps.filter { !$0.hasPause && !$0.startIsUncertain }.map(\.duration).min() }
    var averageLap: Double? { laps.isEmpty ? nil : lapTimes.reduce(0, +) / Double(laps.count) }
    /// Meter per seconde over de rijtijd.
    var averageSpeed: Double? { movingTime > 0 && distance > 0 ? distance / movingTime : nil }

    private static func buckets(_ l: [LocationSample]) -> [Double] {
        let valid = l.filter { $0.speed >= 0 }
        guard valid.count >= 25 else { return [] }
        let n = valid.count / 25
        return (0..<25).map { i in valid[(i * n)..<((i + 1) * n)].reduce(0) { $0 + $1.speed } / Double(n) * 3.6 }
    }

    static func make(_ url: URL, size: Int) throws -> SessionSummary {
        let r = try RecordingFile.read(url)
        let a = SessionAnalyzer.run(r)
        let h = r.header
        let laps = h.venue == .tour ? [] : a.laps
        let tour = a.tour
        let lapTime = laps.reduce(0) { $0 + $1.duration - $1.paused }
        let step = max(1, r.locations.count / 400)
        return SessionSummary(
            id: h.id, file: url.lastPathComponent, size: size, start: h.start, sport: h.sport, venue: h.venue, source: h.source,
            lapLength: h.lapLength, duration: r.duration,
            movingTime: h.venue == .tour ? tour.movingTime : lapTime,
            distance: h.venue == .tour ? tour.distance : Double(laps.count) * h.lapLength,
            estimated: h.venue == .tour ? tour.estimatedDistance : 0,
            laps: laps.map { .init(duration: $0.duration, isEstimate: $0.isEstimate, startIsUncertain: $0.startIsUncertain,
                                   hasPause: $0.hasPause, suggestedSplit: $0.suggestedSplit) },
            splits: h.venue == .tour ? tour.splits.map { .init(from: $0.from, to: $0.to, movingTime: $0.movingTime) } : [],
            route: stride(from: 0, to: r.locations.count, by: step).map { [r.locations[$0].latitude, r.locations[$0].longitude] },
            hadLine: a.detector.line != nil,
            speeds: h.venue == .tour ? Self.buckets(r.locations) : [])
    }
}

/// Een bewaarde baan (BA-1).
struct Rink: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var length: Double
    var indoor: Bool
    var sport: Sport
    var latitude: Double?
    var longitude: Double?
    var hasLine = false
    /// De richting waarin je bij de lijn schaatst, in graden vanaf het noorden. Voor de getekende baan op Strava.
    var course: Double?
}

/// Alle sessies, banen en keuzes op dit toestel.
@MainActor
final class Library: ObservableObject {
    @Published var sessions: [SessionSummary] = []
    @Published private(set) var loading = false
    @Published var rinks: [Rink] = [] { didSet { save(rinks, "rinks") } }
    @Published var sport: Sport { didSet { defaults.set(sport.rawValue, forKey: "sport") } }
    @Published var goals: [String: Double] { didSet { defaults.set(goals, forKey: "goals") } }
    @Published var selectedRink: [String: UUID] = [:] { didSet { save(selectedRink, "selectedRink") } }
    @Published var welcomed: Bool { didSet { defaults.set(welcomed, forKey: "welcomed") } }

    /// Sessies die dit toestel alleen als kopie uit het account heeft, met de revisie die de server ervan heeft.
    private(set) var copies: [SessionSummary] = []
    private(set) var copyRevisions: [String: String] = [:]
    /// Hier gewist en nog niet uit het account gehaald.
    private(set) var deletedIDs: Set<String> = []

    private let defaults = UserDefaults.standard
    private var cacheURL: URL { URL.cachesDirectory.appending(path: "sessies-v2.json") }
    /// Niet in de cache-map: het systeem mag die leegmaken, en dit zijn de enige exemplaren op dit toestel.
    private var copiesURL: URL { URL.applicationSupportDirectory.appending(path: "account-sessies.json") }
    private struct CopyFile: Codable { var sessions: [SessionSummary]; var revisions: [String: String] }

    init() {
        sport = defaults.string(forKey: "sport").flatMap(Sport.init) ?? .ice
        goals = (defaults.dictionary(forKey: "goals") as? [String: Double]) ?? [:]
        welcomed = defaults.bool(forKey: "welcomed")
        rinks = load("rinks") ?? []
        selectedRink = load("selectedRink") ?? [:]
        deletedIDs = Set(defaults.stringArray(forKey: "deletedSessions") ?? [])
        if let file = try? JSONDecoder().decode(CopyFile.self, from: Data(contentsOf: copiesURL)) { copies = file.sessions; copyRevisions = file.revisions }
        sessions = (try? JSONDecoder().decode([SessionSummary].self, from: Data(contentsOf: cacheURL))) ?? []
    }

    private func save<T: Encodable>(_ value: T, _ key: String) { defaults.set(try? JSONEncoder().encode(value), forKey: key) }
    private func load<T: Decodable>(_ key: String) -> T? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }

    /// Leest de map opnieuw. Alleen nieuwe of gewijzigde metingen worden doorgerekend.
    func reload() async {
        loading = true
        let known = Dictionary(sessions.map { ($0.file, $0) }, uniquingKeysWith: { a, _ in a })
        let active = SessionStore.active?.lastPathComponent
        let fresh = await Task.detached(priority: .userInitiated) { () -> [SessionSummary] in
            SessionStore.files().compactMap { url in
                guard url.lastPathComponent != active else { return nil }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if let k = known[url.lastPathComponent], k.size == size { return k }
                guard var s = try? SessionSummary.make(url, size: size) else { return nil }
                Library.applyOverrides(&s)
                return s
            }
        }.value
        measured = fresh
        merge()
        loading = false
    }

    /// De sessies die op dit toestel gemeten zijn, zoals `reload` ze het laatst vond.
    private var measured: [SessionSummary]?

    /// Gemeten sessies plus de kopieën uit het account die hier niet gemeten zijn.
    private func merge() {
        let own = measured ?? sessions.filter { !$0.isCopy }
        let ids = Set(own.map(\.id))
        sessions = (own + copies.filter { !ids.contains($0.id) }).sorted { $0.start > $1.start }
        try? JSONEncoder().encode(sessions).write(to: cacheURL, options: .atomic)
    }

    private func saveCopies() {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(CopyFile(sessions: copies, revisions: copyRevisions)).write(to: copiesURL, options: .atomic)
        defaults.set(Array(deletedIDs), forKey: "deletedSessions")
    }

    // MARK: Account (PR-9)

    /// Een sessie uit het account, hier bewaard als kopie.
    func storeCopy(_ s: SessionSummary, revision: String) {
        var copy = s
        copy.cloudOnly = true; copy.file = ""; copy.size = 0
        copies.removeAll { $0.id == copy.id }
        copies.append(copy)
        copyRevisions[copy.syncID] = revision
    }

    /// Een sessie die in het account gewist is, verdwijnt ook hier.
    func removeAfterSync(_ syncID: String) {
        if let s = sessions.first(where: { $0.syncID == syncID }), !s.isCopy { try? SessionStore.delete(s.url); measured?.removeAll { $0.id == s.id } }
        copies.removeAll { $0.syncID == syncID }
        copyRevisions[syncID] = nil
    }

    /// Na een geslaagde ronde synchroniseren: wat gewist moest worden is gewist.
    func finishSync(deleted: [String]) {
        deletedIDs.subtract(deleted)
        saveCopies()
        merge()
    }

    /// Zelf het aantal rondes opgeven voor een sessie waarin de app er geen vond. De tijd wordt gelijk verdeeld.
    func setManualLaps(_ n: Int, for id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        var s = sessions[i]
        s.manualLaps = n
        s.laps = n > 0 ? Array(repeating: .init(duration: s.duration / Double(n), isEstimate: true, startIsUncertain: false, hasPause: false), count: n) : []
        s.distance = Double(n) * s.lapLength
        s.movingTime = s.duration
        sessions[i] = s
        defaults.set(n, forKey: "manual." + id.uuidString)
        try? JSONEncoder().encode(sessions).write(to: cacheURL, options: .atomic)
    }

    /// Wat je zelf hebt aangepast, opnieuw toepassen op een vers doorgerekende sessie.
    nonisolated static func applyOverrides(_ s: inout SessionSummary) {
        let d = UserDefaults.standard
        let manual = d.integer(forKey: "manual." + s.id.uuidString)
        if manual > 0, s.laps.isEmpty, !s.isTour {
            s.manualLaps = manual
            s.laps = Array(repeating: .init(duration: s.duration / Double(manual), isEstimate: true, startIsUncertain: false, hasPause: false), count: manual)
            s.movingTime = s.duration
        }
        for lap in d.array(forKey: "split." + s.id.uuidString) as? [Int] ?? [] where s.laps.indices.contains(lap) {
            var half = s.laps[lap]
            half.duration /= 2; half.suggestedSplit = nil; half.isEstimate = true
            s.laps.replaceSubrange(lap...lap, with: [half, half])
        }
        if !s.isTour { s.distance = Double(s.laps.count) * s.lapLength }
    }

    func saveCache() { try? JSONEncoder().encode(sessions).write(to: cacheURL, options: .atomic) }

    func delete(_ s: SessionSummary) {
        if !s.isCopy { try? SessionStore.delete(s.url) }
        forget([s])
        sessions.removeAll { $0.id == s.id }
        try? JSONEncoder().encode(sessions).write(to: cacheURL, options: .atomic)
    }

    func deleteEverything() {
        for s in sessions where !s.isCopy { try? SessionStore.delete(s.url) }
        forget(sessions)
        sessions = []; rinks = []; selectedRink = [:]
        try? FileManager.default.removeItem(at: cacheURL)
    }

    /// Onthoudt dat deze sessies gewist zijn, zodat ze ook uit het account gaan en niet terugkomen.
    private func forget(_ list: [SessionSummary]) {
        let ids = Set(list.map(\.id))
        deletedIDs.formUnion(list.map(\.syncID))
        copies.removeAll { ids.contains($0.id) }
        for s in list { copyRevisions[s.syncID] = nil }
        measured?.removeAll { ids.contains($0.id) }
        saveCopies()
    }

    // MARK: Seizoen

    /// IJs: van 1 juli tot en met 30 juni. Skeeler: het kalenderjaar.
    func seasonStart(_ sport: Sport, now: Date = .now) -> Date {
        let cal = Calendar.current
        var c = cal.dateComponents([.year, .month], from: now)
        if sport == .ice { if (c.month ?? 1) < 7 { c.year = (c.year ?? 0) - 1 }; c.month = 7 } else { c.month = 1 }
        c.day = 1
        return cal.date(from: c) ?? now
    }

    func season(_ sport: Sport) -> [SessionSummary] {
        let from = seasonStart(sport)
        return sessions.filter { $0.sport == sport && $0.start >= from }
    }

    func goal(_ sport: Sport) -> Double { goals[sport.rawValue] ?? (sport == .ice ? 400 : 500) }

    func rink(for sport: Sport) -> Rink? {
        let mine = rinks.filter { $0.sport == sport }
        return mine.first { $0.id == selectedRink[sport.rawValue] } ?? mine.first
    }

    func rinkName(_ id: UUID) -> String? { defaults.string(forKey: "rink." + id.uuidString) }
    func setRinkName(_ name: String, for id: UUID) { defaults.set(name, forKey: "rink." + id.uuidString) }
}
