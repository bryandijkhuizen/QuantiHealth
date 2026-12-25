import XCTest

final class BodyStatsTests: XCTestCase {
    private let json = """
    {"entries":[
      {"date":"2026-12-10","type":"waist","value":83.2,"unit":"cm","source":"progressa"},
      {"date":"2026-10-01","type":"waist","value":86,"unit":"cm","source":"progressa"},
      {"date":"2026-11-20","type":"waist","value":84,"unit":"cm","source":"progressa"},
      {"date":"2026-09-01","type":"neck","value":38,"unit":"cm","source":"progressa"},
      {"date":"2026-12-10","type":"weight","value":79.2,"unit":"kg","source":"apple_health"},
      {"date":"not a day","type":"weight","value":1,"unit":"kg","source":"apple_health"}
    ],"count":6,"latest":{}}
    """

    func testSeriesKeepTheLatestValueAndTheChangeInsideThePeriod() throws {
        let body = try BodyMeasurements.decode(Data(json.utf8))
        XCTAssertEqual(body.entries.count, 5)
        let series = body.series(from: DayMath.day(2026, 11, 1), to: DayMath.day(2026, 12, 25))
        XCTAssertEqual(series.map(\.type), ["weight", "waist", "neck"])
        let waist = series[1]
        XCTAssertEqual(waist.points.map(\.value), [84, 83.2])
        XCTAssertEqual(waist.change ?? 0, -0.8, accuracy: 0.001)
        XCTAssertEqual(BodyMeasurements.changeText(waist.change, unit: "cm"), "−0.8 cm in this period")
        // Measured before the period: still listed with its latest value, without a change.
        XCTAssertEqual(series[2].latest.value, 38)
        XCTAssertTrue(series[2].points.isEmpty)
        XCTAssertNil(series[0].change)
    }

    func testSampleIsTheSameEveryTimeAndCoversEveryKind() {
        let today = DayMath.day(2026, 12, 25)
        XCTAssertEqual(BodyMeasurements.sample(today: today), BodyMeasurements.sample(today: today))
        XCTAssertEqual(BodyMeasurements.sample(today: today).series(from: today - 90, to: today).count, BodyMeasurements.titles.count)
    }
}
