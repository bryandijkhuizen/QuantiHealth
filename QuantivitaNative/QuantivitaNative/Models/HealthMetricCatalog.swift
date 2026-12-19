import Foundation

/// Metrics that get the shared detail screen (RDMetricDetailScreen): the vitals without a
/// screen of their own, and the daily totals from Today's activity and nutrition cards.
enum HealthMetric: String, CaseIterable, Hashable, Identifiable {
    case respiratoryRate, wristTemperature, oxygenSaturation
    case steps, activeEnergy, restingEnergy, totalEnergy, exerciseMinutes, distance, flightsClimbed, dietaryEnergy, water

    var id: String { rawValue }

    var title: String {
        switch self {
        case .respiratoryRate: return "Respiratory rate"
        case .wristTemperature: return "Wrist temperature"
        case .oxygenSaturation: return "Blood oxygen"
        case .steps: return "Steps"
        case .activeEnergy: return "Active energy"
        case .restingEnergy: return "Resting energy"
        case .totalEnergy: return "Total energy"
        case .exerciseMinutes: return "Exercise"
        case .distance: return "Walking + running distance"
        case .flightsClimbed: return "Flights climbed"
        case .dietaryEnergy: return "Food energy"
        case .water: return "Water"
        }
    }

    var unit: String {
        switch self {
        case .respiratoryRate: return "/min"
        case .wristTemperature: return "°C"
        case .oxygenSaturation: return "%"
        case .steps: return "steps"
        case .activeEnergy, .restingEnergy, .totalEnergy, .dietaryEnergy: return "kcal"
        case .exerciseMinutes: return "min"
        case .distance: return "km"
        case .flightsClimbed: return "floors"
        case .water: return "ml"
        }
    }

    var fractionDigits: Int {
        switch self {
        case .respiratoryRate, .wristTemperature, .distance: return 1
        default: return 0
        }
    }

    /// Daily totals are summed per day; vitals are one reading (averaged) per night.
    var isDailyTotal: Bool {
        switch self {
        case .steps, .activeEnergy, .restingEnergy, .totalEnergy, .exerciseMinutes, .distance, .flightsClimbed, .dietaryEnergy, .water: return true
        default: return false
        }
    }

    var goodDirection: BiomarkerGoodDirection {
        switch self {
        case .respiratoryRate, .wristTemperature: return .lowerIsBetter
        default: return .higherIsBetter
        }
    }

    var explanation: String {
        switch self {
        case .respiratoryRate:
            return "Breaths per minute while you sleep. It is very stable from night to night, so a rise of 1–2 breaths can be an early sign of illness, alcohol or strain."
        case .wristTemperature:
            return "Your wrist temperature during sleep compared with your own normal. Changes of a few tenths of a degree can come from illness, alcohol, a warm room or your cycle."
        case .oxygenSaturation:
            return "How much oxygen your blood carries. Most healthy readings sit between 95 and 100%. Single low readings are often a loose watch, not a problem."
        case .steps:
            return "All steps from your iPhone and Apple Watch for each day."
        case .activeEnergy:
            return "Calories burned by moving, on top of what your body uses at rest."
        case .restingEnergy:
            return "Calories your body uses at rest to keep you alive: breathing, circulation, temperature. Apple estimates it from your age, sex, height and weight."
        case .totalEnergy:
            return "Active plus resting energy: everything you burned that day."
        case .exerciseMinutes:
            return "Minutes of brisk activity or more, the green Exercise ring on Apple Watch."
        case .distance:
            return "Distance walked and run, from your iPhone and Apple Watch."
        case .flightsClimbed:
            return "Floors climbed, about 3 metres of height each, counted by your iPhone's barometer."
        case .dietaryEnergy:
            return "Food energy you logged in Apple Health, from any app that writes nutrition."
        case .water:
            return "Water you logged in Apple Health."
        }
    }
}

/// Summary numbers for a metric over a period.
struct MetricPeriodStats: Equatable {
    let average: Double
    let minimum: Double
    let maximum: Double
    let days: Int

    static func make(_ samples: [BiomarkerSample]) -> MetricPeriodStats? {
        let values = samples.map(\.value)
        guard let minimum = values.min(), let maximum = values.max() else { return nil }
        return MetricPeriodStats(average: values.reduce(0, +) / Double(values.count), minimum: minimum, maximum: maximum, days: values.count)
    }
}

extension HealthMetric {
    /// Adds two daily series day by day (active + resting = total energy).
    static func summedByDay(_ first: [BiomarkerSample], _ second: [BiomarkerSample], calendar: Calendar = .current) -> [BiomarkerSample] {
        var totals: [Date: Double] = [:]
        for sample in first + second { totals[calendar.startOfDay(for: sample.date), default: 0] += sample.value }
        return totals.map { BiomarkerSample(date: $0.key, value: $0.value) }.sorted { $0.date < $1.date }
    }
}

/// Today's activity totals that HealthSummary does not carry.
struct TodayActivity: Equatable {
    var exerciseMinutes = 0.0
    var distanceKm = 0.0
    var flightsClimbed = 0.0
}
