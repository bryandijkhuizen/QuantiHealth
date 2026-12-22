import XCTest
@testable import VitaskateKit
import SkateSimulatie

final class LapTests: XCTestCase {
    /// De norm uit hoofdstuk 11 geldt over alle sessies samen, niet per sessie.
    private func check(_ s: SkateSimulator, seeds: ClosedRange<UInt64> = 1...5, file: StaticString = #filePath, line: UInt = #line) {
        var laps = 0, wrong = 0, errors: [Double] = []
        for seed in seeds {
            var s = s
            s.seed = seed
            let o = s.run()
            let c = Comparison(laps: LapDetector.run(o.recording).laps, passages: o.passages)
            XCTAssertLessThanOrEqual(c.missed + c.extra, 1, "seed \(seed)", file: file, line: line)
            laps += c.referenceLaps; wrong += c.missed + c.extra; errors += c.errors
        }
        let indoor = s.venue == .indoor
        let accuracy = 1 - Double(wrong) / Double(laps), median = errors.median ?? .infinity
        print("RESULTAAT \(s.venue) \(Int(s.lapLength)) m, \(s.speed) m/s, arm \(Int(s.armSwing)): \(accuracy * 100) %, mediaan \(median) s")
        XCTAssertGreaterThanOrEqual(accuracy, indoor ? 0.98 : 0.99, file: file, line: line)
        XCTAssertLessThanOrEqual(median, indoor ? 1.0 : 0.5, file: file, line: line)
    }

    func testIndoorWatch() { check(SkateSimulator()) }
    func testIndoorPocket() { var s = SkateSimulator(); s.armSwing = 0; check(s) }
    func testIndoorSlow() { var s = SkateSimulator(); s.speed = 5; s.laps = 10; check(s) }
    func testIndoorFast() { var s = SkateSimulator(); s.speed = 13; check(s) }
    func testClockwise() { var s = SkateSimulator(); s.clockwise = true; check(s) }
    func testSmallRink() { var s = SkateSimulator(); s.lapLength = 50; s.speed = 4.5; s.armSwing = 0; s.armOnBack = false; check(s) }
    /// Bekende grens: op 50 m duurt een bocht nauwelijks langer dan een armbeweging.
    /// Aan de pols haalt de telling de norm daar niet.
    func testSmallRinkOnWristIsKnownLimit() {
        var s = SkateSimulator(); s.lapLength = 50; s.speed = 4.5
        let o = s.run()
        let c = Comparison(laps: LapDetector.run(o.recording).laps, passages: o.passages)
        print("50 m pols: goed \(c.countAccuracy)")
        XCTExpectFailure("50 m aan de pols", strict: false) { XCTAssertTrue(c.meetsNorm(indoor: true)) }
    }
    func testMissedTurnDoesNotShiftLaterLaps() {
        var s = SkateSimulator(); s.armSwing = 0; s.armOnBack = false; s.laps = 12
        for wanted in [11, 12] {                      // tussenbocht en eindbocht van een ronde
            var o = s.run()
            let t = LapDetector.run(o.recording).turns[wanted].middle
            for i in o.recording.motion.indices where abs(o.recording.motion[i].t - t) < 7 {
                o.recording.motion[i].rotation = .init(0, 0, 0)
            }
            let laps = LapDetector.run(o.recording).laps
            let c = Comparison(laps: laps, passages: o.passages)
            XCTAssertEqual(c.extra, 0)
            XCTAssertLessThanOrEqual(c.missed, 1)
            XCTAssertEqual(laps.compactMap(\.suggestedSplit).count, c.missed)
            XCTAssertLessThan(c.medianError ?? 9, 0.6)
        }
    }
    func testMediumRink() { var s = SkateSimulator(); s.lapLength = 200; s.speed = 7; check(s) }
    func testOutdoor() { var s = SkateSimulator(); s.venue = .outdoor; check(s) }
    func testOutdoorWithoutMotion() {
        var s = SkateSimulator(); s.venue = .outdoor
        var o = s.run()
        o.recording.motion = []
        let c = Comparison(laps: LapDetector.run(o.recording).laps, passages: o.passages)
        XCTAssertEqual(c.missed + c.extra, 0)
    }

    func testPauseIsMarkedAndNotSplit() {
        for venue in [Venue.indoor, .outdoor] {
            var s = SkateSimulator(); s.venue = venue; s.laps = 10; s.pauseAfterLap = 5
            let laps = LapDetector.run(s.run().recording).laps
            XCTAssertEqual(laps.count, 10)
            let paused = laps.filter(\.hasPause)
            XCTAssertEqual(paused.count, 1, "\(venue)")
            XCTAssertEqual(paused.first?.paused ?? 0, 40, accuracy: 8)
            XCTAssertNil(paused.first?.suggestedSplit)
        }
    }

    func testTurningAroundIsNoLap() {
        for venue in [Venue.indoor, .outdoor] {
            var s = SkateSimulator(); s.venue = venue; s.laps = 10; s.turnAroundAfterLap = 5
            XCTAssertEqual(LapDetector.run(s.run().recording).laps.count, 10, "\(venue)")
        }
    }

    func testMissedPassageGetsSuggestionButIsNotApplied() {
        var s = SkateSimulator(); s.venue = .outdoor; s.laps = 10
        var o = s.run()
        let p = o.passages[6]
        o.recording.locations.removeAll { abs($0.t - p) < 10 }
        let laps = LapDetector.run(o.recording).laps
        XCTAssertEqual(laps.count, 9)
        XCTAssertEqual(laps.compactMap(\.suggestedSplit), [2])
    }

    func testTurnAnglesAndCompasslessYaw() {
        var s = SkateSimulator(); s.armSwing = 0; s.laps = 5
        let d = LapDetector.run(s.run().recording)
        XCTAssertEqual(d.turns.count, 10)
        for t in d.turns { XCTAssertEqual(t.angle, 180, accuracy: 15) }
    }

    func testStandingStillGivesNoLaps() {
        var s = SkateSimulator(); s.laps = 1; s.gyroBias = 1
        var r = s.run().recording
        r.motion = r.motion.filter { $0.t < 19 }
        XCTAssertTrue(LapDetector.run(r).laps.isEmpty)
    }
}

final class ComparisonTests: XCTestCase {
    private func laps(_ ends: [Double]) -> [Lap] {
        zip(ends, ends.dropFirst()).enumerated().map { Lap(number: $0 + 1, start: $1.0, end: $1.1, source: .gps) }
    }
    func testMissedAndExtraDoNotCancel() {
        let passages = stride(from: 0.0, through: 400, by: 40).map { $0 }
        var found = passages
        found.remove(at: 4)                       // één gemist
        found.insert(222, at: 5)                  // één te veel
        let c = Comparison(laps: laps(found.sorted()), passages: passages)
        XCTAssertEqual(c.missed, 1)
        XCTAssertEqual(c.extra, 1)
        XCTAssertEqual(c.countAccuracy, 0.8, accuracy: 0.001)
    }
    func testUnknownClock() {
        let times = [41.0, 39, 38, 42, 40, 37, 39.5]
        let p = times.reduce(into: [0.0]) { $0.append($0.last! + $1) }
        let c = Comparison(laps: laps(p.map { $0 + 512 }), passages: p, sameClock: false)
        XCTAssertEqual(c.missed + c.extra, 0)
        XCTAssertEqual(c.medianError ?? 1, 0, accuracy: 0.001)
    }
    func testNoLapsFound() {
        let c = Comparison(laps: [], passages: [0, 40, 80])
        XCTAssertEqual(c.missed, 2)
        XCTAssertFalse(c.meetsNorm(indoor: true))
    }
}

final class TourTests: XCTestCase {
    func testDistanceStopAndSplits() {
        for seed in UInt64(1)...5 {
            let s = SkateSimulator.tour(kilometers: 12, seed: seed)
            let a = TourAnalysis(s.recording)
            XCTAssertEqual(a.distance, s.distance, accuracy: 0.02 * s.distance)
            XCTAssertEqual(a.movingTime, s.movingTime, accuracy: 10)
            XCTAssertEqual(a.splits.count, 3)
            XCTAssertEqual(a.splits.map(\.movingTime).reduce(0, +), a.movingTime, accuracy: 0.001)
            XCTAssertEqual(a.estimatedDistance, 0)
        }
    }
    func testGapIsEstimated() {
        let s = SkateSimulator.tour(kilometers: 12, gpsGap: true)
        let a = TourAnalysis(s.recording)
        XCTAssertEqual(a.estimatedDistance, 40 * 7, accuracy: 60)
        XCTAssertEqual(a.distance, s.distance, accuracy: 0.02 * s.distance)
    }
}

final class FileTests: XCTestCase {
    func testRoundTripAndTruncation() throws {
        var s = SkateSimulator(); s.venue = .outdoor; s.laps = 2
        var r = s.run().recording
        r.heartRates = [(3, 120), (8, 131)]
        let data = try RecordingFile.encode(r)
        let back = try RecordingFile.parse(data)
        XCTAssertEqual(back.header, r.header)
        XCTAssertEqual(back.motion.count, r.motion.count)
        XCTAssertEqual(back.locations.count, r.locations.count)
        XCTAssertEqual(back.heartRates.map(\.bpm), [120, 131])
        XCTAssertEqual(back.motion[100].rotation.x, r.motion[100].rotation.x, accuracy: 0.0001)
        XCTAssertNotNil(back.end)

        // De app stopt midden in een regel.
        let motionOnly = Data(data.prefix(data.count / 2))
        let cut = try RecordingFile.parse(motionOnly)
        XCTAssertNil(cut.end)
        XCTAssertGreaterThan(cut.motion.count, 1000)
        for m in cut.motion { XCTAssertEqual(m.gravity.length, 1, accuracy: 0.001) }
    }

    func testWriterSurvivesWithoutClose() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".vslog")
        defer { try? FileManager.default.removeItem(at: url) }
        let h = RecordingHeader(sport: .inline, venue: .outdoor, lapLength: 250, source: .iphone, device: "Test")
        let w = try RecordingWriter(url: url, header: h, flushInterval: 0)
        w.append(Record.marker(12.5))
        XCTAssertNil(w.error)
        XCTAssertEqual(try RecordingFile.read(url).markers, [12.5])
        XCTAssertNil(try RecordingFile.read(url).end)
        w.close(at: 20)
        XCTAssertEqual(try RecordingFile.read(url).end, 20)
        XCTAssertEqual(try RecordingFile.readHeader(url).lapLength, 250)
    }

    func testRejectsOtherFiles() {
        XCTAssertThrowsError(try RecordingFile.parse(Data("hallo\n".utf8)))
    }
}

final class WorkoutPlanTests: XCTestCase {
    private func plan(_ change: (inout SkateSimulator) -> Void, version: Int = 1) -> (WorkoutPlan, Recording) {
        var s = SkateSimulator(); s.laps = 5; s.armSwing = 0; s.armOnBack = false
        change(&s)
        let r = s.run().recording
        return (WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration, version: version), r)
    }

    func testIndoor() {
        let (p, r) = plan { _ in }
        XCTAssertTrue(p.indoor)
        XCTAssertEqual(p.distance, 2000)
        XCTAssertEqual(p.pieces.count, 5)
        XCTAssertTrue(p.pieces.allSatisfy { $0.kind == .lap && $0.isEstimate })
        XCTAssertTrue(p.route.isEmpty)
        XCTAssertEqual(p.end.timeIntervalSince(p.start), r.duration, accuracy: 0.01)
    }

    func testIndoorNeverHasRouteEvenWithLocations() {
        var r = plan { _ in }.1
        r.locations = [.init(t: 5, latitude: 52, longitude: 5, accuracy: 5, speed: 0, course: 0, altitude: 0)]
        XCTAssertTrue(WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration).route.isEmpty)
    }

    func testOutdoorDistanceIsLapsTimesLength() {
        let (p, r) = plan { $0.venue = .outdoor }
        XCTAssertEqual(p.distance, 2000)
        XCTAssertTrue(p.pieces.allSatisfy { $0.source == .gps && !$0.isEstimate })
        XCTAssertEqual(p.route.count, r.locations.count)
    }

    func testPiecesNeverOverlapAndStayInsideWorkout() {
        for venue in [Venue.indoor, .outdoor] {
            let (p, _) = plan { $0.venue = venue; $0.pauseAfterLap = 2 }
            for (a, b) in zip(p.pieces, p.pieces.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start) }
            XCTAssertGreaterThanOrEqual(p.pieces[0].start, p.start)
            XCTAssertLessThanOrEqual(p.pieces.last!.end, p.end)
        }
    }

    func testSpeedIndoorComesFromLaps() {
        let (p, _) = plan { _ in }
        XCTAssertEqual(p.averageSpeed!, 2000 / p.activeDuration, accuracy: 0.001)
        let fastest = p.pieces.map { $0.meters / $0.end.timeIntervalSince($0.start) }.max()!
        XCTAssertEqual(p.maximumSpeed!, fastest, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(p.maximumSpeed!, p.averageSpeed!)
    }

    func testSpeedIgnoresPausesAndGpsSpikes() {
        var (p, r) = plan { $0.venue = .outdoor }
        let whole = p.averageSpeed!
        p.pauses = [p.start...p.start.addingTimeInterval(30)]
        XCTAssertEqual(p.activeDuration, p.end.timeIntervalSince(p.start) - 30, accuracy: 0.001)
        XCTAssertGreaterThan(p.averageSpeed!, whole)
        let calm = p.maximumSpeed!
        XCTAssertLessThan(calm, 20)
        // Eén meetsprong van 90 m/s mag de hoogste snelheid niet bepalen.
        r.locations[r.locations.count / 2].speed = 90
        p = WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration)
        XCTAssertEqual(p.maximumSpeed!, calm, accuracy: 1)
    }

    func testNoSpeedWithoutDistance() {
        var (p, _) = plan { _ in }
        p.pieces = []
        XCTAssertNil(p.averageSpeed)
        XCTAssertNil(p.maximumSpeed)
    }

    func testRetryUsesSameIdentifiers() {
        let (a, r) = plan { _ in }
        let b = WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration)
        XCTAssertEqual(a, b)
        let ids = a.pieces.map(\.syncID) + [a.syncID, a.routeSyncID]
        XCTAssertEqual(Set(ids).count, ids.count)
        var other = r; other.header.id = UUID()
        XCTAssertNotEqual(WorkoutPlan(SessionAnalyzer.run(other), duration: r.duration).syncID, a.syncID)
    }

    func testSuggestionDoesNotChangeDistance() {
        var s = SkateSimulator(); s.venue = .outdoor; s.laps = 8
        var o = s.run()
        o.recording.locations.removeAll { abs($0.t - o.passages[5]) < 10 }
        let a = SessionAnalyzer.run(o.recording)
        XCTAssertEqual(a.laps.compactMap(\.suggestedSplit), [2])
        XCTAssertEqual(WorkoutPlan(a, duration: o.recording.duration).distance, 7 * 400)
    }

    func testTour() {
        let s = SkateSimulator.tour(kilometers: 12, gpsGap: true)
        let a = SessionAnalyzer.run(s.recording)
        let p = WorkoutPlan(a, duration: s.recording.duration)
        XCTAssertFalse(p.indoor)
        XCTAssertNil(p.lapLength)
        XCTAssertEqual(p.pieces.map(\.kind), [.segment, .segment, .segment])
        XCTAssertEqual(p.distance, s.distance, accuracy: 0.02 * s.distance)
        XCTAssertEqual(p.route.count, s.recording.locations.count)     // geen verzonnen punten in het gat
        for (x, y) in zip(p.pieces, p.pieces.dropFirst()) { XCTAssertEqual(x.end, y.start) }
    }

    func testPauseButton() {
        var r = SkateSimulator.tour(kilometers: 6, stop: false).recording
        let before = TourAnalysis(r)
        r.pauses = [100...200]
        let after = TourAnalysis(r)
        XCTAssertEqual(before.movingTime - after.movingTime, 100, accuracy: 2)
        XCTAssertLessThan(after.distance, before.distance - 500)
        let p = WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration)
        XCTAssertEqual(p.pauses.count, 1)
        XCTAssertEqual(p.distance, after.distance, accuracy: 0.001)
    }

    func testButtonAndStandstillDoNotCountTwice() {
        var s = SkateSimulator(); s.laps = 6; s.pauseAfterLap = 3
        var r = s.run().recording
        let still = SessionAnalyzer.run(r).laps.first(where: \.hasPause)!.paused
        let stop = SessionAnalyzer.run(r).detector.stillPauses[1]
        r.pauses = [(stop.lowerBound + 2)...(stop.upperBound - 2)]
        XCTAssertEqual(SessionAnalyzer.run(r).laps.first(where: \.hasPause)!.paused, still, accuracy: 0.01)
    }

    func testOneWriter() {
        XCTAssertTrue(HealthState.mayWrite(state: nil, source: .watch, thisDevice: .watch))
        XCTAssertTrue(HealthState.mayWrite(state: .failed, source: .iphone, thisDevice: .iphone))
        XCTAssertFalse(HealthState.mayWrite(state: nil, source: .watch, thisDevice: .iphone))
        XCTAssertFalse(HealthState.mayWrite(state: .saved, source: .iphone, thisDevice: .iphone))
        XCTAssertFalse(HealthState.mayWrite(state: .otherDevice, source: .iphone, thisDevice: .iphone))
    }
}

final class RecoveryTests: XCTestCase {
    /// De app stopt halverwege, gaat verder in hetzelfde bestand en komt op hetzelfde uit.
    func testContinueAfterCrash() throws {
        var s = SkateSimulator(); s.venue = .outdoor; s.laps = 6
        let r = s.run().recording
        let all = try RecordingFile.encode(r)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".vslog")
        defer { try? FileManager.default.removeItem(at: url) }
        // Halve regel aan het eind.
        var text = RecordingFile.line(Record.motion(r.motion[0]))
        text.removeLast(7)
        try (Data(try RecordingFile.headerLine(r.header).utf8) + Data(text.utf8)).write(to: url)
        let w = try RecordingWriter(continuing: url, flushInterval: 0)
        w.append(.pause(3)); w.append(.resume(8)); w.close(at: 9)
        let back = try RecordingFile.read(url)
        XCTAssertTrue(back.motion.isEmpty)
        XCTAssertEqual(back.pauses, [3...8])
        XCTAssertEqual(back.end, 9)

        // Regel voor regel afspelen geeft hetzelfde als in één keer rekenen.
        try all.write(to: url)
        var events: [Record] = []
        try RecordingFile.replay(url) { events.append($0) }
        var live = SessionAnalyzer(header: r.header)
        for e in events.enumerated().sorted(by: { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }) { live.add(e.element) }
        XCTAssertEqual(live.laps.count, 6)
        XCTAssertEqual(live.laps.count, SessionAnalyzer.run(r).laps.count)
    }
}
