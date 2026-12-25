import XCTest

/// "Done when": the totals on Overview equal those on the sport pages.
final class OverviewTotalsTests: XCTestCase {
    func testOverviewTotalsEqualSportPages() throws {
        let sample = try Dashboard.loadSample(from: XCTUnwrap(Bundle(for: Self.self).url(forResource: "SampleTraining", withExtension: "json")))
        let data = sample.data
        for key in PeriodKey.allCases {
            let p = Period.make(key, data: data)
            let everything = data.current(nil, p)
            var seconds = 0.0, count = 0
            for sport in data.sports {
                let ws = data.current(sport, p)
                seconds += Stats.seconds(ws)
                count += ws.count
                // The weekly hours chart on Overview adds up to the sport's own total.
                let weekly = data.buckets(everything, p, unit: .week).reduce(0.0) { $0 + Stats.seconds($1.workouts.filter { $0.sport == sport }) }
                XCTAssertEqual(weekly, Stats.seconds(ws), accuracy: 1e-6, "\(sport) \(key.rawValue)")
            }
            XCTAssertEqual(seconds, Stats.seconds(everything), accuracy: 1e-6)
            XCTAssertEqual(count, everything.count)
            let insights = Insights.forOverview(data, p)
            XCTAssertLessThanOrEqual(insights.count, 3)
            for sport in data.sports { XCTAssertLessThanOrEqual(Insights.forSport(sport, data, p).count, 3) }
        }
    }
}
