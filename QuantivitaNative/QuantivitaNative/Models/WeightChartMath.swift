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

    /// 7-day trailing average per weigh-in, so daily water swings don't dominate
    /// (docs/design/insights/screens/TrendsV2.dc.html).
    static func trend(from samples: [WeightSample], days: Int = 7, calendar: Calendar = .current) -> [ChartPoint] {
        let sorted = samples.sorted { $0.date < $1.date }
        return sorted.compactMap { sample in
            guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: sample.date)) else { return nil }
            let window = sorted.filter { $0.date >= start && $0.date <= sample.date }.map(\.kg)
            guard !window.isEmpty else { return nil }
            return ChartPoint(date: sample.date, kg: window.reduce(0, +) / Double(window.count))
        }
    }

    /// Least-squares slope of the trend in kg per week. nil with fewer than 2 points or
    /// less than a week between first and last.
    static func ratePerWeek(_ points: [ChartPoint]) -> Double? {
        guard points.count >= 2, let first = points.first?.date, let last = points.last?.date,
              last.timeIntervalSince(first) >= 7 * 86_400 else { return nil }
        let xs = points.map { $0.date.timeIntervalSince(first) / (7 * 86_400) }
        let ys = points.map(\.kg)
        let meanX = xs.reduce(0, +) / Double(xs.count), meanY = ys.reduce(0, +) / Double(ys.count)
        let denominator = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        guard denominator > 0 else { return nil }
        return zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) } / denominator
    }
}
