import XCTest
@testable import QuantivitaNative

final class StressScorerTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 789_999_300)
    private let baseline = MetricBaseline(median: log(50), mad: 0.15, sampleCount: 60)

    private func heart(_ bpm: Double, blocks: Int, context: HeartContext = .resting, from offset: Int = 0) -> [HeartSample] {
        (0..<blocks).flatMap { block in
            (0..<3).map { i in HeartSample(date: start.addingTimeInterval(Double((offset + block) * 900 + i * 300)), bpm: bpm, context: context, source: "Watch") }
        }
    }

    func testNeedsAnHourOfStillAwakeTime() {
        XCTAssertNil(StressScorer.calculate(heart: heart(70, blocks: 3), hrv: [], restingHeartRate: 55, hrvBaseline: nil))
        XCTAssertNotNil(StressScorer.calculate(heart: heart(70, blocks: 4), hrv: [], restingHeartRate: 55, hrvBaseline: nil))
    }

    func testWorkoutWalkingAndSleepAreNotScored() {
        let moving = heart(140, blocks: 4, context: .workout) + heart(110, blocks: 4, context: .walking, from: 4) + heart(50, blocks: 4, context: .asleep, from: 8)
        XCTAssertNil(StressScorer.calculate(heart: moving, hrv: [], restingHeartRate: 55, hrvBaseline: nil))
    }

    func testHeartRateNearRestingReadsAsRestAndRaisedAsHigher() {
        let calm = StressScorer.calculate(heart: heart(58, blocks: 8), hrv: [], restingHeartRate: 55, hrvBaseline: nil)
        let tense = StressScorer.calculate(heart: heart(80, blocks: 8), hrv: [], restingHeartRate: 55, hrvBaseline: nil)
        XCTAssertEqual(calm?.level, .rest)
        XCTAssertEqual(calm?.score, 10)
        XCTAssertEqual(tense?.level, .high)
        XCTAssertEqual(tense?.minutes(.high), 120)
    }

    func testHRVBelowPersonalNormalRaisesStress() {
        XCTAssertEqual(StressScorer.hrvStress(sdnn: 50, baseline: baseline), 24, accuracy: 1)
        let low = 50 * exp(-1.4826 * 0.15 * 2)
        XCTAssertGreaterThan(StressScorer.hrvStress(sdnn: low, baseline: baseline), 75)
        XCTAssertLessThan(StressScorer.hrvStress(sdnn: 80, baseline: baseline), 10)
    }

    func testHRVReadingsDuringExcludedTimeAreIgnored() {
        let readings = (0..<4).map { BiomarkerSample(date: start.addingTimeInterval(Double($0 * 900)), value: 25) }
        let all = StressScorer.calculate(heart: [], hrv: readings, restingHeartRate: nil, hrvBaseline: baseline)
        XCTAssertEqual(all?.hrvReadings, 4)
        let asleep = StressScorer.calculate(heart: [], hrv: readings, restingHeartRate: nil, hrvBaseline: baseline, excluded: [DateInterval(start: start, duration: 3600)])
        XCTAssertNil(asleep)
    }

    func testBlendsHRVAndHeartRate() {
        let readings = (0..<4).map { BiomarkerSample(date: start.addingTimeInterval(Double($0 * 900 + 60)), value: 50) }
        let result = StressScorer.calculate(heart: heart(70, blocks: 4), hrv: readings, restingHeartRate: 55, hrvBaseline: baseline)
        // HRV at baseline ≈ 24, heart rate +15 bpm = 50 → 0.6 × 24 + 0.4 × 50 ≈ 34.
        XCTAssertEqual(Double(result?.score ?? 0), 34, accuracy: 1)
    }

    func testBaselineNeedsThreeReadings() {
        let day = start.addingTimeInterval(86_400 * 2)
        XCTAssertNil(StressScorer.hrvBaseline([BiomarkerSample(date: start, value: 40)], before: day))
        let readings = [40.0, 50, 60].map { BiomarkerSample(date: start, value: $0) }
        XCTAssertEqual(StressScorer.hrvBaseline(readings, before: day)?.median ?? 0, log(50), accuracy: 0.0001)
    }

    func testBodyBatteryRechargesOnlyInRestBand() {
        let rest = DailyScoringEngine.bodyBattery(recovery: 80, sleep: 85, strain: 50, stress: 20, activeEnergy: 360, steps: 6000)
        let high = DailyScoringEngine.bodyBattery(recovery: 80, sleep: 85, strain: 50, stress: 80, activeEnergy: 360, steps: 6000)
        XCTAssertTrue(rest.factors.contains { $0.label == "Low-stress recharge" })
        XCTAssertFalse(high.factors.contains { $0.label == "Low-stress recharge" })
        XCTAssertGreaterThan(rest.score, high.score + 15)
    }
}
