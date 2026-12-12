import XCTest
@testable import QuantivitaNative

final class StravaMetricsCalculatorTests: XCTestCase {
    func testIntensityFactorDividesNormalizedPowerByFTP() {
        XCTAssertEqual(StravaMetricsCalculator.intensityFactor(normalizedPowerWatts: 210, ftpWatts: 280), 0.75)
    }

    func testIntensityFactorIsNilWithoutNormalizedPowerOrFTP() {
        XCTAssertNil(StravaMetricsCalculator.intensityFactor(normalizedPowerWatts: nil, ftpWatts: 280))
        XCTAssertNil(StravaMetricsCalculator.intensityFactor(normalizedPowerWatts: 210, ftpWatts: nil))
        XCTAssertNil(StravaMetricsCalculator.intensityFactor(normalizedPowerWatts: 210, ftpWatts: 0))
    }

    func testTrainingStressScoreMatchesTheStandardFormula() {
        // A 1-hour ride exactly at FTP (IF 1.0) scores 100 TSS by definition.
        let tss = StravaMetricsCalculator.trainingStressScore(normalizedPowerWatts: 250, ftpWatts: 250, durationSeconds: 3600)
        XCTAssertEqual(tss!, 100, accuracy: 0.001)
    }

    func testTrainingStressScoreScalesWithDuration() {
        let oneHour = StravaMetricsCalculator.trainingStressScore(normalizedPowerWatts: 200, ftpWatts: 250, durationSeconds: 3600)!
        let halfHour = StravaMetricsCalculator.trainingStressScore(normalizedPowerWatts: 200, ftpWatts: 250, durationSeconds: 1800)!
        XCTAssertEqual(oneHour, halfHour * 2, accuracy: 0.001)
    }

    func testTrainingStressScoreIsNilWithoutDuration() {
        XCTAssertNil(StravaMetricsCalculator.trainingStressScore(normalizedPowerWatts: 200, ftpWatts: 250, durationSeconds: nil))
        XCTAssertNil(StravaMetricsCalculator.trainingStressScore(normalizedPowerWatts: 200, ftpWatts: 250, durationSeconds: 0))
    }

    func testEffectiveFTPPrefersQuantivitaSettingOverStrava() {
        XCTAssertEqual(StravaMetricsCalculator.effectiveFTPWatts(quantivitaFTPWatts: 260, stravaFTPWatts: 240), 260)
    }

    func testEffectiveFTPFallsBackToStravaWhenQuantivitaHasNone() {
        XCTAssertEqual(StravaMetricsCalculator.effectiveFTPWatts(quantivitaFTPWatts: nil, stravaFTPWatts: 240), 240)
        XCTAssertNil(StravaMetricsCalculator.effectiveFTPWatts(quantivitaFTPWatts: nil, stravaFTPWatts: nil))
        XCTAssertNil(StravaMetricsCalculator.effectiveFTPWatts(quantivitaFTPWatts: 0, stravaFTPWatts: nil))
    }

    func testPowerZoneMinutesBucketsDurationWeightedTimeByFTPFraction() {
        // FTP 200: zone bounds at 110 (55%), 150 (75%), 180 (90%), 210 (105%).
        let time: [Double] = [0, 60, 120, 180, 240]
        let watts: [Double] = [100, 100, 160, 160, 300]
        let minutes = StravaMetricsCalculator.powerZoneMinutes(watts: watts, timeSeconds: time, ftpWatts: 200)
        XCTAssertEqual(minutes[1] ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(minutes[3] ?? 0, 2, accuracy: 0.001)
        XCTAssertEqual(minutes[5] ?? 0, 1, accuracy: 0.001)
    }

    func testPowerZoneMinutesIsEmptyWithoutAnFTP() {
        XCTAssertTrue(StravaMetricsCalculator.powerZoneMinutes(watts: [100, 200], timeSeconds: [0, 60], ftpWatts: 0).isEmpty)
    }
}
