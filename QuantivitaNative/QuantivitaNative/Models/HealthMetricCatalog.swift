import Foundation

/// Metrics that get the shared detail screen (RDMetricDetailScreen): the vitals without a
/// screen of their own, and the daily totals from Today's activity and nutrition cards.
enum HealthMetric: String, CaseIterable, Hashable, Identifiable {
    case respiratoryRate, wristTemperature, oxygenSaturation
    case steps, activeEnergy, dietaryEnergy, water

    var id: String { rawValue }

    var title: String {
        switch self {
        case .respiratoryRate: return "Respiratory rate"
        case .wristTemperature: return "Wrist temperature"
        case .oxygenSaturation: return "Blood oxygen"
        case .steps: return "Steps"
        case .activeEnergy: return "Active energy"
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
        case .activeEnergy, .dietaryEnergy: return "kcal"
        case .water: return "ml"
        }
    }

    var fractionDigits: Int {
        switch self {
        case .respiratoryRate, .wristTemperature: return 1
        default: return 0
        }
    }

    /// Daily totals are summed per day; vitals are one reading (averaged) per night.
    var isDailyTotal: Bool {
        switch self {
        case .steps, .activeEnergy, .dietaryEnergy, .water: return true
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
