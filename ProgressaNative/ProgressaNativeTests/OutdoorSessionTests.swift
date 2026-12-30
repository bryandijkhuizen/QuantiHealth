import CoreLocation
import XCTest
@testable import ProgressaNative

@MainActor
final class OutdoorSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    /// `meters` north of the start, `seconds` after it.
    private func point(_ meters: Double, _ seconds: TimeInterval, accuracy: Double = 5) -> CLLocation {
        CLLocation(coordinate: .init(latitude: 52 + meters / 111_195, longitude: 4), altitude: 0, horizontalAccuracy: accuracy,
                   verticalAccuracy: 5, timestamp: start.addingTimeInterval(seconds))
    }

    func testPauseStopsTheClockAndResumeGoesOn() {
        var track = OutdoorTrack(startedAt: start)
        track.pause(at: start.addingTimeInterval(60))
        XCTAssertEqual(track.elapsed(at: start.addingTimeInterval(200)), 60)
        track.resume(at: start.addingTimeInterval(300))
        XCTAssertEqual(track.elapsed(at: start.addingTimeInterval(330)), 90)
    }

    func testTheWayDuringAPauseDoesNotCount() {
        var track = OutdoorTrack(startedAt: start)
        track.add(point(0, 0)); track.add(point(100, 30))
        track.pause(at: start.addingTimeInterval(30))
        XCTAssertFalse(track.add(point(300, 60)))
        track.resume(at: start.addingTimeInterval(90))
        track.add(point(600, 91)); track.add(point(700, 120))
        XCTAssertEqual(track.distanceMeters, 200, accuracy: 2)
        XCTAssertEqual(track.segments.map(\.count), [2, 2])
    }

    func testTimePerKilometerLeavesOutPauses() {
        var track = OutdoorTrack(startedAt: start)
        track.add(point(0, 0)); track.add(point(500, 150))
        track.pause(at: start.addingTimeInterval(150))
        track.resume(at: start.addingTimeInterval(450))
        track.add(point(500, 451)); track.add(point(1_600, 451 + 330))
        XCTAssertEqual(track.splits.map(\.kilometer), [1])
        XCTAssertEqual(track.splits[0].seconds, 301, accuracy: 2)
        XCTAssertEqual(OutdoorTrack.paceText(300), "5:00")
        XCTAssertEqual(OutdoorTrack.paceText(nil), "–")
    }

    func testGPSStrengthAndInaccurateLocations() {
        var track = OutdoorTrack(startedAt: start)
        XCTAssertEqual(track.gps, .none)
        XCTAssertFalse(track.add(point(0, 1, accuracy: 80)))
        XCTAssertEqual(track.gps, .weak)
        XCTAssertTrue(track.add(point(0, 2, accuracy: 8)))
        XCTAssertEqual(track.gps, .strong)
        XCTAssertFalse(track.add(point(0, -5)), "from before the start")
    }

    func testMinimisingKeepsRecordingAndTheTargetStays() {
        var time = start
        let session = OutdoorSession(usesGPS: false, now: { time })
        session.open(.run, target: "8 km")
        session.start()
        session.isPresented = false
        time += 600
        session.receive([point(0, 1), point(200, 60)])
        session.open(.cycle)
        XCTAssertEqual(session.phase, .recording)
        XCTAssertEqual(session.activity, .run)
        XCTAssertEqual(session.target, "8 km")
        XCTAssertEqual(session.track!.elapsed(at: time), 600)
        XCTAssertEqual(session.track!.distanceMeters, 200, accuracy: 2)
    }

    func testOpeningAgainWhenTheScreenDidNotAppear() async {
        let session = OutdoorSession(usesGPS: false)
        session.open(.cycle)
        session.start()
        var seen: [Bool] = []
        let watching = session.$isPresented.dropFirst().sink { seen.append($0) }
        session.open()
        try? await Task.sleep(for: .milliseconds(400))
        watching.cancel()
        XCTAssertEqual(seen, [false, true])
        XCTAssertEqual(session.activity, .cycle)
        XCTAssertTrue(session.isActive)
    }

    func testAFailedSaveKeepsTheRecordingAndASecondTrySavesTheSameTime() async {
        var time = start
        let session = OutdoorSession(usesGPS: false, now: { time })
        session.start()
        time += 300
        await session.finish { _ in "No access" }
        XCTAssertEqual(session.phase, .paused)
        XCTAssertEqual(session.saveProblem, "No access")

        time += 500
        var saved: OutdoorRecording?
        await session.finish { saved = $0; return nil }
        XCTAssertEqual(saved?.activeSeconds, 300)
        XCTAssertEqual(saved?.end, start.addingTimeInterval(300))
        XCTAssertFalse(session.isActive)
    }
}
