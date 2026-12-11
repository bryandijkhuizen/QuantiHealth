import Foundation

/// The four session kinds from docs/design/mind/PROMPT.md §1/§3. Raw value is also the
/// UserDefaults key suffix for "last chosen settings per type" (MindSettingsStore) and the
/// HealthKit metadata tag written on every Quantivita mindfulSession sample.
enum MindSessionType: String, CaseIterable, Codable, Identifiable, Hashable {
    case meditate
    case calmDown
    case bodyScan
    case openTimer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .meditate: return "Meditate"
        case .calmDown: return "Calm down"
        case .bodyScan: return "Body scan"
        case .openTimer: return "Open timer"
        }
    }

    var hint: String {
        switch self {
        case .meditate: return "Silent or with bells"
        case .calmDown: return "Guided breathing"
        case .bodyScan: return "Head to toe"
        case .openTimer: return "Just record"
        }
    }

    var systemImage: String {
        switch self {
        case .meditate: return "figure.mind.and.body"
        case .calmDown: return "wind"
        case .bodyScan: return "figure.stand"
        case .openTimer: return "timer"
        }
    }

    /// Calm down's quick-start tile on MindHome (screen 38) starts a session directly with
    /// this default, skipping MindSetup entirely — every other type opens setup first.
    var quickStartDurationMinutes: Int? { self == .calmDown ? 3 : nil }

    /// Body scan's own default when opened via setup (screen 39's per-type duration default).
    var defaultDurationMinutes: Int {
        switch self {
        case .meditate: return 10
        case .calmDown: return 3
        case .bodyScan: return 10
        case .openTimer: return 0
        }
    }
}

/// 3 / 5 / 10 / 15 / 20 minutes, or 0 = open-ended ("∞" in the mockup).
enum MindDuration: Int, CaseIterable, Codable, Hashable {
    case threeMin = 3
    case fiveMin = 5
    case tenMin = 10
    case fifteenMin = 15
    case twentyMin = 20
    case openEnded = 0

    var label: String { self == .openEnded ? "∞" : "\(rawValue)" }
    var seconds: TimeInterval? { self == .openEnded ? nil : TimeInterval(rawValue * 60) }
}

enum MindSound: String, CaseIterable, Codable, Hashable {
    case silence
    case rain
    case forest

    var title: String {
        switch self {
        case .silence: return "Silence"
        case .rain: return "Rain"
        case .forest: return "Forest"
        }
    }

    /// Local, looping audio file name (no extension) under Resources — nil for silence.
    var resourceName: String? { self == .silence ? nil : rawValue }
}

/// Off, or every N minutes — 0 means "off" when persisted (see MindSettingsStore).
enum MindIntervalBell: Int, CaseIterable, Codable, Hashable {
    case off = 0
    case everyMinute = 1
    case everyFiveMinutes = 5
    case everyTenMinutes = 10

    var title: String {
        switch self {
        case .off: return "Off"
        case .everyMinute: return "Every 1 min"
        case .everyFiveMinutes: return "Every 5 min"
        case .everyTenMinutes: return "Every 10 min"
        }
    }
}

/// What MindSetup (screen 39) hands to the session screen when "Start" is tapped.
struct MindSessionConfig: Codable, Equatable, Hashable {
    var type: MindSessionType
    var duration: MindDuration
    var sound: MindSound
    var intervalBell: MindIntervalBell
    var recordWithWatch: Bool

    /// The hard-coded fallback for a type that's never been started before — kept here
    /// (rather than on MindSettingsStore, which this file must stay independent of so it
    /// can compile into the Watch target too) as the one default every call site shares.
    static func defaultConfig(for type: MindSessionType) -> MindSessionConfig {
        MindSessionConfig(
            type: type,
            duration: MindDuration(rawValue: type.defaultDurationMinutes) ?? .tenMin,
            sound: .silence,
            intervalBell: .off,
            recordWithWatch: true
        )
    }
}

/// A session Quantivita itself recorded — the local record kept alongside (and reconciled
/// with) the HKCategorySample eventually visible in Apple Health. `externalId` is the same
/// dedup tag used on the HealthKit sample's metadata (HKMetadataKeyExternalUUID), so a
/// session that has already round-tripped through Health is never shown twice (see
/// MindMomentDeduplicator).
struct MindSession: Codable, Equatable, Identifiable, Hashable {
    var id: String
    var externalId: String
    var type: MindSessionType
    var startedAt: Date
    var endedAt: Date
    var config: MindSessionConfig
    var heartRateStartBpm: Double?
    var heartRateEndBpm: Double?
    var heartRateAvgBpm: Double?
    /// Guided (counted, not measured) breaths — only meaningful for Calm down.
    var guidedBreathCount: Int?
    var savedToHealth: Bool
    var checkIn: MindCheckIn?

    var durationMinutes: Double { max(0, endedAt.timeIntervalSince(startedAt) / 60) }
}

/// The 7-point "How do you feel now?" scale (screen 41) plus the optional mood labels.
/// `scalePosition` is 0...6 (0 = Very unpleasant, 6 = Very pleasant); `valence` is the
/// HKStateOfMind-compatible -1...1 mapping (see MindValenceMapper).
struct MindCheckIn: Codable, Equatable, Hashable {
    static let scaleLabels = [
        "Very unpleasant", "Unpleasant", "Slightly unpleasant",
        "Neutral", "Slightly pleasant", "Pleasant", "Very pleasant",
    ]
    static let availableTags = ["Calm", "Relieved", "Focused", "Grateful", "Tired", "Stressed"]

    var scalePosition: Int
    var labels: [String]
    var createdAt: Date
    /// true once written as an HKStateOfMind sample (iOS 18+); false means it only ever
    /// existed in MindSettingsStore's local-only fallback (pre-iOS 18, or a write failure).
    var savedToHealth: Bool

    var valence: Double { MindValenceMapper.valence(forScalePosition: scalePosition) }
    var moodLabel: String { Self.scaleLabels[max(0, min(Self.scaleLabels.count - 1, scalePosition))] }
}

/// Where a mindful moment in the "All mindful moments" list (screen 38) came from.
enum MindMomentSource: Equatable {
    case quantivita
    case appleMindfulness
    case otherApp(String)
    case stateOfMind
}

enum MindMomentKind: Equatable {
    case session(durationMinutes: Double)
    case stateOfMind(valence: Double, labels: [String])
}

/// One combined row in "All mindful moments" — built fresh from HealthKit (plus any
/// not-yet-round-tripped local MindSession) by MindMomentDeduplicator, never persisted on
/// its own.
struct MindMoment: Identifiable, Equatable {
    var id: String
    var date: Date
    var endDate: Date
    var source: MindMomentSource
    var kind: MindMomentKind
    var quantivitaHeartRateStart: Double? = nil
    var quantivitaHeartRateEnd: Double? = nil
    var externalId: String? = nil

    var isSession: Bool {
        if case .session = kind { return true }
        return false
    }

    var sourceLabel: String {
        switch source {
        case .quantivita: return "Quantivita"
        case .appleMindfulness: return "Apple Mindfulness"
        case .otherApp(let name): return name
        case .stateOfMind: return "State of mind"
        }
    }
}

/// MindHome's filter chips (screen 38).
enum MindMomentFilter: String, CaseIterable {
    case all = "All"
    case sessions = "Sessions"
    case stateOfMind = "State of mind"

    func matches(_ moment: MindMoment) -> Bool {
        switch self {
        case .all: return true
        case .sessions: return moment.isSession
        case .stateOfMind: return !moment.isSession
        }
    }
}

/// Weekly card + per-day bars (screen 38), derived by MindStatsCalculator.
struct MindWeeklyStats: Equatable {
    var totalMinutesThisWeek: Double
    var streakDays: Int
    /// Calendar-day start -> total mindful minutes that day (any source), for the 7 bars.
    var minutesPerDay: [Date: Double]
}

/// Heart rate before/after plus the small chart (screen 41). HRV is included only when
/// MindKitService actually found real HRV samples bracketing the session — never a guess,
/// per the spec ("we meten HRV zelf niet").
struct MindSummaryVitals: Equatable {
    var heartRateStartBpm: Double?
    var heartRateEndBpm: Double?
    var heartRateSeries: [Double]
    var hrvBeforeMs: Double?
    var hrvAfterMs: Double?
}
