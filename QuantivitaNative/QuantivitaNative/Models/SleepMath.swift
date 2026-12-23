import Foundation

enum SleepStage: String, CaseIterable, Equatable {
    case awake = "Awake"
    case rem = "REM"
    case core = "Core"
    case deep = "Deep"
    case unspecified = "Asleep"
    case inBed = "In bed"

    /// Hypnogram row, top to bottom.
    var order: Int {
        switch self {
        case .awake, .inBed: return 0
        case .rem: return 1
        case .core, .unspecified: return 2
        case .deep: return 3
        }
    }

    var isAsleep: Bool { self == .rem || self == .core || self == .deep || self == .unspecified }
}

struct SleepInterval: Equatable, Identifiable {
    let stage: SleepStage
    let start: Date
    let end: Date
    var id: String { "\(stage.rawValue)-\(start.timeIntervalSince1970)" }
    var minutes: Double { max(end.timeIntervalSince(start), 0) / 60 }
}

/// One night's main sleep, dated by the morning it ends (Insights phase 3: sleep screen).
struct SleepNight: Identifiable, Equatable {
    let date: Date
    let bedtime: Date
    let wake: Date
    let asleepMinutes: Double
    let remMinutes: Double
    let coreMinutes: Double
    let deepMinutes: Double
    let awakeMinutes: Double
    let segments: [SleepInterval]
    /// Minutes marked "in bed" inside the main sleep; 0 when no source records that.
    var inBedMinutes = 0.0
    var id: Date { date }
    var hasStages: Bool { remMinutes + coreMinutes + deepMinutes > 0 }

    /// Hours relative to midnight of the night's morning: 23:30 is -0.5, 07:00 is 7.
    var dayDetail: SleepDayDetail {
        SleepDayDetail(date: date, remMinutes: remMinutes, deepMinutes: deepMinutes, awakeMinutes: awakeMinutes, inBedMinutes: inBedMinutes)
    }

    func clockHours(_ date: Date, calendar: Calendar = .current) -> Double {
        date.timeIntervalSince(calendar.startOfDay(for: self.date)) / 3600
    }
}

enum SleepMath {
    /// A break longer than this starts a new session, same rule as HealthKitService.
    static let sessionGap: TimeInterval = 90 * 60

    /// Groups intervals into nights (morning date: ends before 18:00 counts for that day,
    /// later for the next) and keeps each night's longest session as its main sleep.
    static func nights(from intervals: [SleepInterval], calendar: Calendar = .current) -> [SleepNight] {
        let grouped = Dictionary(grouping: intervals) { interval -> Date in
            let day = calendar.startOfDay(for: interval.end)
            let hour = calendar.component(.hour, from: interval.end)
            return hour < 18 ? day : (calendar.date(byAdding: .day, value: 1, to: day) ?? day)
        }
        return grouped.compactMap { day, nightIntervals in night(day, nightIntervals) }
            .sorted { $0.date < $1.date }
    }

    static func night(_ day: Date, _ intervals: [SleepInterval]) -> SleepNight? {
        let sorted = intervals.sorted { $0.start < $1.start }
        guard let first = sorted.first else { return nil }
        var sessions: [(start: Date, end: Date)] = [(first.start, first.end)]
        for interval in sorted.dropFirst() {
            if interval.start.timeIntervalSince(sessions[sessions.count - 1].end) <= sessionGap {
                sessions[sessions.count - 1].end = max(sessions[sessions.count - 1].end, interval.end)
            } else {
                sessions.append((interval.start, interval.end))
            }
        }
        guard let main = sessions.max(by: { $0.end.timeIntervalSince($0.start) < $1.end.timeIntervalSince($1.start) }) else { return nil }
        let inside = sorted.compactMap { interval -> SleepInterval? in
            let start = max(interval.start, main.start), end = min(interval.end, main.end)
            return start < end ? SleepInterval(stage: interval.stage, start: start, end: end) : nil
        }
        func minutes(_ stages: [SleepStage]) -> Double {
            unionMinutes(inside.filter { stages.contains($0.stage) })
        }
        let asleep = minutes([.rem, .core, .deep, .unspecified])
        guard asleep > 0 else { return nil }
        let asleepSegments = inside.filter { $0.stage.isAsleep || $0.stage == .awake }
        let bedtime = asleepSegments.map(\.start).min() ?? main.start
        let wake = asleepSegments.map(\.end).max() ?? main.end
        return SleepNight(
            date: day, bedtime: bedtime, wake: wake, asleepMinutes: asleep,
            remMinutes: minutes([.rem]), coreMinutes: minutes([.core]), deepMinutes: minutes([.deep]),
            awakeMinutes: minutes([.awake]),
            segments: asleepSegments.sorted { $0.start < $1.start },
            inBedMinutes: minutes([.inBed])
        )
    }

    /// Minutes covered by the intervals, overlaps counted once (several sources can
    /// report the same stretch).
    static func unionMinutes(_ intervals: [SleepInterval]) -> Double {
        let sorted = intervals.sorted { $0.start < $1.start }
        var total: TimeInterval = 0
        var current: (start: Date, end: Date)?
        for interval in sorted {
            if let open = current, interval.start <= open.end {
                current = (open.start, max(open.end, interval.end))
            } else {
                if let open = current { total += open.end.timeIntervalSince(open.start) }
                current = (interval.start, interval.end)
            }
        }
        if let open = current { total += open.end.timeIntervalSince(open.start) }
        return total / 60
    }

    /// Standard deviation in minutes of bedtimes; nil with fewer than 3 nights.
    static func bedtimeSpreadMinutes(_ nights: [SleepNight], calendar: Calendar = .current) -> Double? {
        guard nights.count >= 3 else { return nil }
        let values = nights.map { $0.clockHours($0.bedtime, calendar: calendar) * 60 }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return variance.squareRoot()
    }

    static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    static func formatDuration(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return "\(total / 60)h \(String(format: "%02d", total % 60))m"
    }

    static func formatClock(hours: Double) -> String {
        var minutes = Int((hours * 60).rounded())
        minutes = ((minutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
