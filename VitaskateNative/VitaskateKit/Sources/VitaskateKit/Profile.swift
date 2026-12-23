import Foundation

/// Wie er schaatst (hoofdstuk 14). Staat altijd op het toestel; met een account ook op de server.
public struct Profile: Codable, Equatable, Sendable {
    public enum Sex: String, Codable, Sendable, CaseIterable { case female, male, other }
    /// Waar een lichaamsgegeven vandaan komt. Wat je zelf invult gaat altijd voor (PR-4).
    public enum Origin: String, Codable, Sendable {
        case typed, quantivita, health
        /// Ingevuld in een andere Vita-app en via het gedeelde profiel hier gekomen (PR-8).
        case vita
    }

    public var name = ""
    public var sport: Sport?
    public var homeRink = ""
    public var lapLength: Double?
    public var weightKg: Double?
    /// Wanneer het gewicht gemeten is, als het uit Quantivita of Apple Gezondheid komt.
    public var weightMeasuredAt: Date?
    public var heightCm: Double?
    public var birthYear: Int?
    public var sex: Sex?
    /// Laatste wijziging van sport, vaste baan of baanlengte. De nieuwste wint bij het synchroniseren.
    public var updatedAt = Date(timeIntervalSince1970: 0)
    /// Per gedeeld veld (naam en lichaamsgegevens) wanneer het is ingevuld. Het nieuwste wint per veld,
    /// ook als het uit een andere Vita-app komt.
    public var stamps: [String: Date] = [:]
    /// Alleen op het toestel: per veld de herkomst.
    public var origins: [String: Origin] = [:]

    /// De velden die alle Vita-apps delen.
    public static let sharedFields = ["name", "weightKg", "heightCm", "birthYear", "sex"]

    /// Eén gedeeld veld zoals het over de lijn gaat. `value` nil betekent: leeggemaakt.
    public struct Shared: Equatable, Sendable {
        public var value: String?, updatedAt: Date, by: String
        public init(value: String?, updatedAt: Date, by: String) { self.value = value; self.updatedAt = updatedAt; self.by = by }
    }

    public init() {}

    /// Lichaamsgegevens van buiten: uit Quantivita of Apple Gezondheid.
    public struct Body: Equatable, Sendable {
        public var weightKg: Double?, heightCm: Double?, birthYear: Int?, sex: Sex?
        /// Wanneer het gewicht gemeten is.
        public var weightDate: Date?
        public init(weightKg: Double? = nil, weightDate: Date? = nil, heightCm: Double? = nil, birthYear: Int? = nil, sex: Sex? = nil) {
            self.weightKg = weightKg; self.weightDate = weightDate; self.heightCm = heightCm; self.birthYear = birthYear; self.sex = sex
        }
    }

    /// Hoogstens twee letters voor het rondje met initialen.
    public var initials: String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" }).filter { $0.first?.isLetter == true }
        guard let first = words.first?.first else { return "" }
        let last = words.count > 1 ? words.last?.first : nil
        return (String(first) + (last.map { String($0) } ?? "")).uppercased()
    }

    public var age: Int? { age(on: .now) }
    public func age(on date: Date) -> Int? {
        birthYear.map { Calendar(identifier: .gregorian).component(.year, from: date) - $0 }
    }

    /// Een veld dat de schaatser zelf invult. `field` is de naam van een gedeeld veld; zonder is het een
    /// schaatsvoorkeur. Telt als wijziging voor het synchroniseren.
    public mutating func type<T: Equatable>(_ path: WritableKeyPath<Profile, T>, _ value: T, field: String? = nil, now: Date = .now) {
        guard self[keyPath: path] != value else { return }
        self[keyPath: path] = value
        if let field { origins[field] = .typed; stamps[field] = now } else { updatedAt = now }
        if field == "weightKg" { weightMeasuredAt = nil }
    }

    /// Wat er van dit profiel naar het gedeelde profiel gaat: alleen wat zelf is ingevuld.
    public func shared(by app: String) -> [String: Shared] {
        var result: [String: Shared] = [:]
        for field in Self.sharedFields where origins[field] == .typed {
            if let at = stamps[field] { result[field] = Shared(value: value(of: field), updatedAt: at, by: app) }
        }
        return result
    }

    /// Neemt uit het gedeelde profiel over wat daar nieuwer is dan hier. Geeft terug of er iets veranderde.
    @discardableResult
    public mutating func adopt(_ shared: [String: Shared], app: String) -> Bool {
        let before = self
        for field in Self.sharedFields {
            guard let theirs = shared[field], theirs.updatedAt > (stamps[field] ?? .distantPast) else { continue }
            // Een leeg veld van elders wist niet wat Quantivita of Apple Gezondheid hier heeft ingevuld.
            if theirs.value == nil, origins[field] != .typed, origins[field] != .vita { stamps[field] = theirs.updatedAt; continue }
            guard set(field, theirs.value) else { continue }
            stamps[field] = theirs.updatedAt
            origins[field] = theirs.value == nil ? nil : (theirs.by == app ? .typed : .vita)
        }
        return self != before
    }

    private mutating func set(_ field: String, _ value: String?) -> Bool {
        switch field {
        case "name": name = value ?? ""
        case "weightKg":
            if let value { guard let v = Double(value) else { return false }; weightKg = v } else { weightKg = nil }
            weightMeasuredAt = nil
        case "heightCm": if let value { guard let v = Double(value) else { return false }; heightCm = v } else { heightCm = nil }
        case "birthYear": if let value { guard let v = Int(value) ?? Double(value).map({ Int($0) }) else { return false }; birthYear = v } else { birthYear = nil }
        case "sex": if let value { guard let v = Sex(rawValue: value) else { return false }; sex = v } else { sex = nil }
        default: return false
        }
        return true
    }

    /// Vult lichaamsgegevens aan van buiten. Wat zelf is ingevuld blijft staan; Quantivita gaat voor
    /// Apple Gezondheid (PR-4). Geeft terug of er iets veranderde.
    @discardableResult
    public mutating func fill(from body: Body, origin: Origin) -> Bool {
        precondition(origin != .typed)
        let before = self
        func may(_ field: String) -> Bool {
            switch origins[field] {
            case .typed, .vita: return false
            case .quantivita: return origin == .quantivita
            case .health, nil: return true
            }
        }
        // Gewicht verandert: tussen Quantivita en Apple Gezondheid wint de nieuwste meting, net als in
        // Vitaplate (PR-4). Is van geen van beide de datum bekend, dan gaat Quantivita voor.
        if let v = body.weightKg, v >= 20, v <= 300, origins["weightKg"] != .typed, origins["weightKg"] != .vita {
            let current = origins["weightKg"]
            let take: Bool
            if weightKg == nil || current == nil { take = true }
            else if let theirs = body.weightDate, let mine = weightMeasuredAt { take = theirs > mine || (theirs == mine && current == origin) }
            else if current == origin { take = true }
            else if (body.weightDate == nil) != (weightMeasuredAt == nil) { take = body.weightDate != nil }
            else { take = origin == .quantivita }
            if take { weightKg = (v * 10).rounded() / 10; weightMeasuredAt = body.weightDate; origins["weightKg"] = origin }
        }
        if let v = body.heightCm, v >= 80, v <= 250, may("heightCm") { heightCm = v.rounded(); origins["heightCm"] = origin }
        if let v = body.birthYear, v >= 1900, may("birthYear") { birthYear = v; origins["birthYear"] = origin }
        if let v = body.sex, may("sex") { sex = v; origins["sex"] = origin }
        return self != before
    }

    private func value(of field: String) -> String? {
        switch field {
        case "name": return name.isEmpty ? nil : name
        case "weightKg": return weightKg.map { String($0) }
        case "heightCm": return heightCm.map { String($0) }
        case "birthYear": return birthYear.map { String($0) }
        case "sex": return sex?.rawValue
        default: return nil
        }
    }
}

/// Persoonlijke records, berekend uit de sessies (PR-5). Niets hiervan wordt apart bewaard.
public struct PersonalRecords: Equatable, Sendable {
    public struct Session: Equatable, Sendable {
        public var id: UUID, start: Date, sport: Sport, isTour: Bool
        public var lapLength, distance, movingTime: Double
        /// Snelste ronde zonder pauze of onzeker begin.
        public var bestLap: Double?
        public init(id: UUID, start: Date, sport: Sport, isTour: Bool, lapLength: Double, distance: Double, movingTime: Double, bestLap: Double?) {
            self.id = id; self.start = start; self.sport = sport; self.isTour = isTour
            self.lapLength = lapLength; self.distance = distance; self.movingTime = movingTime; self.bestLap = bestLap
        }
    }
    public struct Record: Equatable, Sendable {
        public var value: Double, session: UUID, date: Date
    }

    public var sessions = 0
    public var distance = 0.0, movingTime = 0.0
    /// Snelste ronde op de baanlengte waar het vaakst op gereden is.
    public var fastestLap: Record?
    public var fastestLapLength: Double?
    public var longestSession: Record?
    /// Hoogste gemiddelde snelheid in meter per seconde, over een sessie van minstens 1 km.
    public var fastestAverage: Record?

    public init(_ all: [Session], sport: Sport? = nil) {
        let list = all.filter { (sport == nil || $0.sport == sport) && $0.distance > 0 }
        sessions = list.count
        distance = list.reduce(0) { $0 + $1.distance }
        movingTime = list.reduce(0) { $0 + $1.movingTime }
        longestSession = list.max { $0.distance < $1.distance }.map { .init(value: $0.distance, session: $0.id, date: $0.start) }
        fastestAverage = list.filter { $0.distance >= 1000 && $0.movingTime > 0 }
            .max { $0.distance / $0.movingTime < $1.distance / $1.movingTime }
            .map { .init(value: $0.distance / $0.movingTime, session: $0.id, date: $0.start) }
        let withLaps = list.filter { !$0.isTour && ($0.bestLap ?? 0) > 0 }
        let byLength = Dictionary(grouping: withLaps) { Int($0.lapLength.rounded()) }
        if let most = byLength.max(by: { ($0.value.count, -$0.key) < ($1.value.count, -$1.key) }),
           let best = most.value.min(by: { $0.bestLap! < $1.bestLap! }) {
            fastestLapLength = Double(most.key)
            fastestLap = .init(value: best.bestLap!, session: best.id, date: best.start)
        }
    }
}

/// Wat er bij het synchroniseren van sessies moet gebeuren (PR-9). Rekent alleen; het netwerk zit in de app.
public struct SessionSyncPlan: Equatable, Sendable {
    public struct Remote: Equatable, Sendable {
        public var id: String, revision: String?, deleted: Bool
        public init(id: String, revision: String?, deleted: Bool) { self.id = id; self.revision = revision; self.deleted = deleted }
    }

    public var upload: [String] = [], download: [String] = [], deleteLocal: [String] = [], deleteRemote: [String] = []

    /// - Parameters:
    ///   - local: sessies die op dit toestel gemeten zijn, met hun revisie.
    ///   - copies: sessies die dit toestel alleen als kopie van de server heeft, met hun revisie.
    ///   - deleted: sessies die hier gewist zijn en nog niet van de server af zijn.
    public init(local: [String: String], copies: [String: String], deleted: Set<String>, remote: [Remote]) {
        let there = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in deleted where there[id]?.deleted != true { deleteRemote.append(id) }
        for (id, revision) in local where !deleted.contains(id) {
            if let r = there[id], r.deleted { deleteLocal.append(id) }
            else if there[id]?.revision != revision { upload.append(id) }
        }
        for (id, revision) in copies where !deleted.contains(id) && local[id] == nil {
            // Een kopie volgt de server: weg als hij daar gewist is, opnieuw halen als hij daar anders is.
            // Kent de server hem niet, dan gaat hij omhoog: zo raakt na opnieuw inloggen niets kwijt.
            guard let r = there[id] else { upload.append(id); continue }
            if r.deleted { deleteLocal.append(id) } else if r.revision != revision { download.append(id) }
        }
        for r in remote where !r.deleted && local[r.id] == nil && copies[r.id] == nil && !deleted.contains(r.id) { download.append(r.id) }
        upload.sort(); download.sort(); deleteLocal.sort(); deleteRemote.sort()
    }

    public var isEmpty: Bool { upload.isEmpty && download.isEmpty && deleteLocal.isEmpty && deleteRemote.isEmpty }
}
