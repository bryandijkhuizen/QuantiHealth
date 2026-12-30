import XCTest
@testable import ProgressaNative

@MainActor
final class RestTimerTests: XCTestCase {
    private let defaults = UserDefaults(suiteName: "rest-\(UUID())")!
    private let alerts = FakeAlerts()
    private var time = Date(timeIntervalSince1970: 1_750_000_000)

    private func makeTimer() -> RestTimer { RestTimer(defaults: defaults, alerts: alerts, now: { self.time }) }

    func testStartUsesTheSettingAndSchedulesTheAlertForTheEnd() {
        let timer = makeTimer()
        timer.settings.seconds = 120
        timer.start()

        XCTAssertEqual(timer.countdown?.remaining(at: time), 120)
        XCTAssertEqual(alerts.scheduled, time.addingTimeInterval(120))
        XCTAssertEqual(RestCountdown.text(120), "2:00")
    }

    func testTimeInTheBackgroundCounts() {
        let timer = makeTimer()
        timer.start(seconds: 90)
        time += 60
        XCTAssertEqual(timer.countdown?.remaining(at: time), 30)
    }

    func testARestThatEndedInTheBackgroundIsGoneWithoutASecondAlert() {
        let timer = makeTimer()
        timer.start(seconds: 90)
        time += 300
        timer.finishIfOver(inFront: false)
        XCTAssertNil(timer.countdown)
        XCTAssertEqual(alerts.played, 0)
    }

    func testARestThatEndsInTheAppVibratesOnce() {
        let timer = makeTimer()
        timer.start(seconds: 90)
        time += 90
        timer.finishIfOver(inFront: true)
        timer.finishIfOver(inFront: true)
        XCTAssertEqual(alerts.played, 1)
    }

    func testARunningRestSurvivesARestartAndAnEndedOneDoesNot() {
        makeTimer().start(seconds: 90)
        time += 30
        XCTAssertEqual(makeTimer().countdown?.remaining(at: time), 60)
        time += 61
        XCTAssertNil(makeTimer().countdown)
    }

    func testAddingMovesTheAlertAndTakingOffTooMuchEndsTheRest() {
        let timer = makeTimer()
        timer.start(seconds: 60)
        timer.add(15)
        XCTAssertEqual(alerts.scheduled, time.addingTimeInterval(75))
        timer.add(-90)
        XCTAssertNil(timer.countdown)
        XCTAssertNil(alerts.scheduled)
    }

    func testTurningTheAlertOffCancelsItWhileTheTimerGoesOn() {
        let timer = makeTimer()
        timer.start(seconds: 60)
        timer.settings.alertEnabled = false
        XCTAssertNil(alerts.scheduled)
        XCTAssertNotNil(timer.countdown)
        XCTAssertFalse(makeTimer().settings.alertEnabled)
    }
}

@MainActor
final class FakeAlerts: RestAlerting {
    var scheduled: Date?
    var played = 0
    func schedule(at date: Date) { scheduled = date }
    func cancel() { scheduled = nil }
    func playInApp() { played += 1 }
}
