import Foundation

/// The four facts the Vita apps share. How active someone is stays in Vitaplate: it is this app's own scale.
enum SharedField: String, CaseIterable, Codable, Sendable {
    case weightKg, heightCm, birthYear, sex
}

/// What Vitaplate remembers about sharing: when each fact was last set, and which came from another Vita app.
struct ProfileSharing: Codable, Equatable, Sendable {
    /// Per fact: when it was typed here, or when the app it came from set it.
    var stamps: [String: Date] = [:]
    /// Facts that another Vita app set. They are not sent back as Vitaplate's own.
    var fromVita: Set<String> = []
    /// Height, birth year or sex that were filled in from Quantivita and not changed here.
    /// They keep following Quantivita and are not sent as Vitaplate's own.
    var fromQuantivita: Set<String> = []
    /// True when the weight is a measurement Quantivita knows, not one from Apple Health on this iPhone.
    var weightFromQuantivita = false
}

/// Where the weight shown in the app came from.
enum WeightSource: Equatable, Sendable { case typed, appleHealth, quantivita, vitaApp }

extension ShareableProfile {
    var weightSource: WeightSource {
        if weightFromHealth { return sharing.weightFromQuantivita ? .quantivita : .appleHealth }
        return sharing.fromVita.contains(SharedField.weightKg.rawValue) ? .vitaApp : .typed
    }
}

/// The profile as far as sharing looks at it.
struct ShareableProfile: Equatable, Sendable {
    var facts: PersonFacts
    var weightDate: Date
    var weightFromHealth: Bool
    var sharing: ProfileSharing
}

/// One fact as it goes to the server.
struct OutgoingField: Encodable, Equatable, Sendable {
    var value: String
    var updatedAt: Date
    var measuredAt: Date?

    enum CodingKeys: String, CodingKey { case value, updatedAt, measuredAt }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Numbers go as numbers, sex as text.
        if let number = Double(value) { try container.encode(number, forKey: .value) } else { try container.encode(value, forKey: .value) }
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(measuredAt, forKey: .measuredAt)
    }
}

/// One fact as the server has it, whichever app set it.
struct RemoteField: Equatable, Sendable {
    var value: String?
    var updatedAt: Date
    var by: String
    var measuredAt: Date?
}

/// The shared profile, and the weight Quantivita knows when the account uses Quantivita.
struct RemoteProfile: Equatable, Sendable {
    var fields: [String: RemoteField] = [:]
    var quantivitaWeightKg: Double?
    var quantivitaWeightDate: Date?
    var quantivitaHeightCm: Double?
    var quantivitaBirthYear: Int?
    var quantivitaSex: String?
}

/// Which facts go to the shared profile and which are taken from it.
/// Order of trust: typed here, then another Vita app or Quantivita, then Apple Health.
enum ProfileShareRule {
    static let app = "vitaplate"
    /// A fact typed before sharing existed has no moment. It fills a gap but never beats a dated one.
    static let undated = Date(timeIntervalSince1970: 0)

    /// The profile after the person saved About you: every fact that changed is theirs, from now.
    static func typing(_ facts: PersonFacts, into profile: ShareableProfile, now: Date = .now) -> ShareableProfile {
        var next = profile
        func mark(_ field: SharedField) {
            next.sharing.stamps[field.rawValue] = now
            next.sharing.fromVita.remove(field.rawValue)
            next.sharing.fromQuantivita.remove(field.rawValue)
        }
        if facts.weightKg != profile.facts.weightKg {
            mark(.weightKg)
            next.weightDate = now
            next.weightFromHealth = false
            next.sharing.weightFromQuantivita = false
        }
        if facts.heightCm != profile.facts.heightCm { mark(.heightCm) }
        if facts.birthYear != profile.facts.birthYear { mark(.birthYear) }
        if facts.sex != profile.facts.sex { mark(.sex) }
        next.facts = facts
        return next
    }

    /// A first profile. Facts that were filled in from the shared profile and left as they were
    /// stay the other app's; the rest was typed here, now.
    static func starting(_ facts: PersonFacts, prefilled remote: RemoteProfile?, now: Date = .now) -> ShareableProfile {
        var next = ShareableProfile(facts: facts, weightDate: now, weightFromHealth: false, sharing: ProfileSharing())
        for field in SharedField.allCases {
            next.sharing.stamps[field.rawValue] = now
            guard let theirs = remote?.fields[field.rawValue], theirs.by != app, let text = theirs.value else { continue }
            let same: Bool = switch field {
            case .weightKg: Double(text) == facts.weightKg
            case .heightCm: Double(text) == facts.heightCm
            case .birthYear: Double(text).map { Int($0) } == facts.birthYear
            case .sex: text == facts.sex.rawValue
            }
            guard same else { continue }
            next.sharing.stamps[field.rawValue] = theirs.updatedAt
            next.sharing.fromVita.insert(field.rawValue)
            if field == .weightKg { next.weightDate = min(theirs.measuredAt ?? theirs.updatedAt, now) }
        }
        // What was filled in from Quantivita and left as it was keeps following Quantivita.
        guard let remote else { return next }
        func open(_ field: SharedField) -> Bool { !next.sharing.fromVita.contains(field.rawValue) }
        if open(.heightCm), remote.quantivitaHeightCm?.rounded() == facts.heightCm { next.sharing.fromQuantivita.insert(SharedField.heightCm.rawValue) }
        if open(.birthYear), remote.quantivitaBirthYear == facts.birthYear { next.sharing.fromQuantivita.insert(SharedField.birthYear.rawValue) }
        if open(.sex), remote.quantivitaSex?.lowercased() == facts.sex.rawValue { next.sharing.fromQuantivita.insert(SharedField.sex.rawValue) }
        if open(.weightKg), let weight = remote.quantivitaWeightKg, (weight * 10).rounded() / 10 == facts.weightKg {
            next.weightDate = min(remote.quantivitaWeightDate ?? now, now)
            next.weightFromHealth = true
            next.sharing.weightFromQuantivita = true
        }
        return next
    }

    /// What About you starts with the first time, so nothing has to be typed that is known already.
    /// Later sources go before earlier ones: Apple Health, then Quantivita, then what was typed in another Vita app.
    static func prefill(shared: RemoteProfile?, health: HealthSnapshot?, year: Int) -> (weightKg: Double?, heightCm: Double?, age: Double?, sex: BiologicalSex?) {
        func text(_ field: SharedField) -> String? { shared?.fields[field.rawValue]?.value }
        let weight = [text(.weightKg).flatMap(Double.init), shared?.quantivitaWeightKg, health?.weightKg]
            .compactMap { $0 }.first { (30...300).contains($0) }
        let height = [text(.heightCm).flatMap(Double.init), shared?.quantivitaHeightCm, health?.heightCm]
            .compactMap { $0 }.first { (120...230).contains($0) }
        let birthYear = [text(.birthYear).flatMap(Double.init).map { Int($0) }, shared?.quantivitaBirthYear, health?.birthYear]
            .compactMap { $0 }.first { (16...100).contains(year - $0) }
        let sex = [text(.sex), shared?.quantivitaSex?.lowercased()].compactMap { $0.flatMap(BiologicalSex.init(rawValue:)) }.first ?? health?.sex
        return (weight.map { ($0 * 10).rounded() / 10 }, height?.rounded(), birthYear.map { Double(year - $0) }, sex)
    }

    /// What Vitaplate sends: only what was typed here. A weight read from Apple Health and
    /// facts taken from another app are not sent.
    static func outgoing(_ profile: ShareableProfile) -> [String: OutgoingField] {
        var result: [String: OutgoingField] = [:]
        for field in SharedField.allCases
        where !profile.sharing.fromVita.contains(field.rawValue) && !profile.sharing.fromQuantivita.contains(field.rawValue) {
            let stamp = profile.sharing.stamps[field.rawValue]
            switch field {
            case .weightKg:
                guard !profile.weightFromHealth else { continue }
                result[field.rawValue] = OutgoingField(
                    value: String(profile.facts.weightKg), updatedAt: stamp ?? profile.weightDate, measuredAt: profile.weightDate
                )
            case .heightCm:
                result[field.rawValue] = OutgoingField(value: String(profile.facts.heightCm), updatedAt: stamp ?? undated)
            case .birthYear:
                result[field.rawValue] = OutgoingField(value: String(profile.facts.birthYear), updatedAt: stamp ?? undated)
            case .sex:
                result[field.rawValue] = OutgoingField(value: profile.facts.sex.rawValue, updatedAt: stamp ?? undated)
            }
        }
        return result
    }

    /// Takes from the shared profile what is newer than what is known here, and a newer
    /// weight from Quantivita. Values Vitaplate cannot calculate with are left alone.
    static func adopting(_ remote: RemoteProfile, into profile: ShareableProfile, year: Int) -> ShareableProfile {
        var next = profile
        for field in SharedField.allCases {
            guard let theirs = remote.fields[field.rawValue], let text = theirs.value else { continue }
            let known = profile.sharing.stamps[field.rawValue] ?? (field == .weightKg ? profile.weightDate : undated)
            guard theirs.updatedAt > known else { continue }
            switch field {
            case .weightKg:
                let measured = theirs.measuredAt ?? theirs.updatedAt
                guard let value = Double(text), (30...300).contains(value), measured > profile.weightDate else { continue }
                next.facts.weightKg = (value * 10).rounded() / 10
                next.weightDate = measured
                next.weightFromHealth = false
                next.sharing.weightFromQuantivita = false
            case .heightCm:
                guard let value = Double(text), (120...230).contains(value) else { continue }
                next.facts.heightCm = value.rounded()
            case .birthYear:
                guard let value = Double(text).map({ Int($0) }), (16...100).contains(year - value) else { continue }
                next.facts.birthYear = value
            case .sex:
                // 'other' exists in the shared profile; the formula here needs female or male, so the person chooses.
                guard let value = BiologicalSex(rawValue: text) else { continue }
                next.facts.sex = value
            }
            next.sharing.stamps[field.rawValue] = theirs.updatedAt
            next.sharing.fromQuantivita.remove(field.rawValue)
            if theirs.by == app { next.sharing.fromVita.remove(field.rawValue) } else { next.sharing.fromVita.insert(field.rawValue) }
        }
        // Quantivita goes before a fact that came from it earlier, and before one that has no
        // moment: typed before the account existed, or read from Apple Health. What was typed
        // since, here or in another Vita app, stays.
        func follows(_ field: SharedField) -> Bool {
            next.sharing.fromQuantivita.contains(field.rawValue)
                || (next.sharing.stamps[field.rawValue] == nil && !next.sharing.fromVita.contains(field.rawValue))
        }
        if follows(.heightCm), let value = remote.quantivitaHeightCm, (120...230).contains(value) {
            next.facts.heightCm = value.rounded()
            next.sharing.fromQuantivita.insert(SharedField.heightCm.rawValue)
        }
        if follows(.birthYear), let value = remote.quantivitaBirthYear, (16...100).contains(year - value) {
            next.facts.birthYear = value
            next.sharing.fromQuantivita.insert(SharedField.birthYear.rawValue)
        }
        if follows(.sex), let value = remote.quantivitaSex.flatMap({ BiologicalSex(rawValue: $0.lowercased()) }) {
            next.facts.sex = value
            next.sharing.fromQuantivita.insert(SharedField.sex.rawValue)
        }
        // Quantivita's weight is a measurement, like Apple Health's: the newest one counts and it is not shared on.
        if let weight = remote.quantivitaWeightKg, let date = remote.quantivitaWeightDate,
           (30...300).contains(weight), date > next.weightDate {
            next.facts.weightKg = (weight * 10).rounded() / 10
            next.weightDate = date
            next.weightFromHealth = true
            next.sharing.weightFromQuantivita = true
        }
        return next
    }
}
