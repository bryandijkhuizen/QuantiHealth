import Foundation

/// Every body measurement: weight from Apple Health, the rest logged in Progressa.
struct BodyMeasurements: Equatable {
    struct Entry: Equatable {
        var day: Day
        var type: String
        var value: Double
        var unit: String
    }

    /// One kind of measurement over a period.
    struct Series: Identifiable, Equatable {
        var type: String
        var title: String
        var unit: String
        /// Inside the period, oldest first.
        var points: [Entry]
        /// The newest measurement ever, also when it is older than the period.
        var latest: Entry
        var id: String { type }

        /// Last minus first inside the period; nil with fewer than two measurements there.
        var change: Double? {
            guard points.count > 1, let first = points.first, let last = points.last else { return nil }
            return last.value - first.value
        }
    }

    /// Oldest first.
    var entries: [Entry]

    static let titles: [(type: String, title: String)] = [
        ("weight", "Weight"), ("body_fat", "Body fat"), ("waist", "Waist"), ("chest", "Chest"), ("hips", "Hips"),
        ("neck", "Neck"), ("left_arm", "Left arm"), ("right_arm", "Right arm"), ("left_thigh", "Left thigh"), ("right_thigh", "Right thigh"),
    ]

    /// One series per kind that was ever measured, in a fixed order.
    func series(from start: Day, to end: Day) -> [Series] {
        Self.titles.compactMap { item in
            let own = entries.filter { $0.type == item.type }
            guard let latest = own.last else { return nil }
            return Series(type: item.type, title: item.title, unit: latest.unit, points: own.filter { $0.day >= start && $0.day <= end }, latest: latest)
        }
    }

    static func changeText(_ change: Double?, unit: String) -> String {
        guard let change else { return "One measurement in this period" }
        if abs(change) < 0.05 { return "No change in this period" }
        return (change > 0 ? "+" : "−") + Fmt.num(abs(change), 1) + " \(unit) in this period"
    }

    /// Reads the server's answer: {"entries":[{"date":"2026-12-10","type":"waist","value":83.2,"unit":"cm"}]}.
    static func decode(_ data: Data) throws -> BodyMeasurements {
        struct Answer: Decodable {
            struct Item: Decodable { var date: String; var type: String; var value: Double; var unit: String }
            var entries: [Item]
        }
        let items = try JSONDecoder().decode(Answer.self, from: data).entries
        let entries = items.compactMap { item in ServerDashboard.day(item.date).map { Entry(day: $0, type: item.type, value: item.value, unit: item.unit) } }
        return BodyMeasurements(entries: entries.sorted { $0.day < $1.day })
    }

    /// Made-up measurements for the sample data; the same on every launch.
    static func sample(today: Day) -> BodyMeasurements {
        var entries: [Entry] = []
        for back in stride(from: 364, through: 0, by: -3) {
            let wave = sin(Double(back) / 9) * 0.4
            entries.append(Entry(day: today - back, type: "weight", value: ((76.8 + Double(back) * 0.008 + wave) * 10).rounded() / 10, unit: "kg"))
        }
        let monthly: [(String, Double, Double, String)] = [
            ("body_fat", 13.9, 0.12, "%"), ("waist", 82.5, 0.2, "cm"), ("chest", 99.5, -0.1, "cm"), ("hips", 96, 0.1, "cm"),
            ("neck", 38, 0, "cm"), ("left_arm", 34.5, -0.08, "cm"), ("right_arm", 34.8, -0.08, "cm"),
            ("left_thigh", 57.5, -0.1, "cm"), ("right_thigh", 57.8, -0.1, "cm"),
        ]
        for back in stride(from: 336, through: 0, by: -28) {
            for (type, now, perMonth, unit) in monthly {
                entries.append(Entry(day: today - back - 4, type: type, value: ((now + perMonth * Double(back) / 28) * 10).rounded() / 10, unit: unit))
            }
        }
        return BodyMeasurements(entries: entries.sorted { $0.day < $1.day })
    }
}
