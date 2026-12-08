import Foundation

/// Pure weight-chart math, shared by RDTrendsScreen and RDWeightHistoryScreen. Moved out of
/// the old UI's WeightHistoryView (deleted in Fase 6) so this data-layer logic survives the
/// old UI's removal without dragging its View along.
enum WeightChartMath {
    struct ChartPoint: Identifiable, Equatable {
        let date: Date
        let kg: Double
        var id: Date { date }
    }

    /// Longer ranges collapse daily HealthKit samples into weekly averages so the chart doesn't drown in points.
    static func chartPoints(
        from samples: [WeightSample], aggregatesByWeek: Bool, calendar: Calendar = .current
    ) -> [ChartPoint] {
        guard aggregatesByWeek else { return samples.map { ChartPoint(date: $0.date, kg: $0.kg) } }
        let weeks = Dictionary(grouping: samples) { sample in
            calendar.dateInterval(of: .weekOfYear, for: sample.date)?.start ?? sample.date
        }
        return weeks.map { weekStart, samples in
            ChartPoint(date: weekStart, kg: samples.map(\.kg).reduce(0, +) / Double(samples.count))
        }.sorted { $0.date < $1.date }
    }

    static func yAxisDomain(for points: [ChartPoint]) -> ClosedRange<Double> {
        let values = points.map(\.kg)
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        guard low < high else { return (low - 1)...(high + 1) }
        let padding = max((high - low) * 0.15, 0.5)
        return (low - padding)...(high + padding)
    }
}
