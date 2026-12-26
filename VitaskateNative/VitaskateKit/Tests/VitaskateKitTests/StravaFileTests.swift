import XCTest
@testable import VitaskateKit
import SkateSimulatie

final class StravaFileTests: XCTestCase {
    private let line = (latitude: 53.2, longitude: 5.8)

    private func make(_ change: (inout SkateSimulator) -> Void) -> (Recording, WorkoutPlan) {
        var s = SkateSimulator(); s.laps = 5; s.armSwing = 0; s.armOnBack = false
        change(&s)
        let r = s.run().recording
        return (r, WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration))
    }

    private func walked(_ f: StravaFile) -> Double {
        let p = f.points.compactMap { p in p.latitude.map { LocationSample(t: p.t, latitude: $0, longitude: p.longitude!, accuracy: 5, speed: 0, course: 0, altitude: 0) } }
        return zip(p, p.dropFirst()).reduce(0) { $0 + Geo.distance($1.0, $1.1) }
    }

    func testOvalIsOneLapLongAndClosed() {
        for length in [50.0, 200, 400] {
            let p = stride(from: 0.0, through: length, by: 0.5).map {
                StravaFile.oval($0, lapLength: length, line: line, course: 30)
            }.map { LocationSample(t: 0, latitude: $0.latitude, longitude: $0.longitude, accuracy: 5, speed: 0, course: 0, altitude: 0) }
            XCTAssertEqual(zip(p, p.dropFirst()).reduce(0) { $0 + Geo.distance($1.0, $1.1) }, length, accuracy: length * 0.005)
            XCTAssertLessThan(Geo.distance(p[0], p[p.count - 1]), 0.01)
            XCTAssertEqual(p[0].latitude, line.latitude, accuracy: 1e-9)
        }
    }

    func testCourseTurnsTheRink() {
        // Een kwart ronde verder lig je recht voor de lijn uit en links ervan: bij koers noord dus ten noordwesten.
        let east = StravaFile.oval(100, lapLength: 400, line: line, course: 90)
        let north = StravaFile.oval(100, lapLength: 400, line: line, course: 0)
        XCTAssertGreaterThan(east.longitude, line.longitude); XCTAssertGreaterThan(east.latitude, line.latitude)
        XCTAssertGreaterThan(north.latitude, line.latitude); XCTAssertLessThan(north.longitude, line.longitude)
        // De eerste meters gaan in de opgegeven richting.
        let start = StravaFile.oval(10, lapLength: 400, line: line, course: 0)
        XCTAssertEqual(start.longitude, line.longitude, accuracy: 1e-9)
        XCTAssertGreaterThan(start.latitude, line.latitude)
    }

    func testIndoorDrawsTheRinkAtTheLine() {
        let (r, plan) = make { _ in }
        let f = StravaFile(r, plan: plan, line: line)
        XCTAssertTrue(f.isDrawn)
        XCTAssertTrue(f.hasMap)
        XCTAssertEqual(f.laps.count, 5)
        XCTAssertEqual(f.distance, 2000)
        XCTAssertEqual(walked(f), 2000, accuracy: 40)
        // Nooit verder van de lijn dan de baan lang is.
        let here = LocationSample(t: 0, latitude: line.latitude, longitude: line.longitude, accuracy: 5, speed: 0, course: 0, altitude: 0)
        XCTAssertTrue(f.points.allSatisfy {
            Geo.distance(here, .init(t: 0, latitude: $0.latitude!, longitude: $0.longitude!, accuracy: 5, speed: 0, course: 0, altitude: 0)) < 200
        })
        XCTAssertTrue(zip(f.points, f.points.dropFirst()).allSatisfy { $1.t.rounded() > $0.t.rounded() && $1.distance >= $0.distance })
    }

    func testIndoorWithoutPlaceHasNoMapButKeepsDistance() {
        let (r, plan) = make { _ in }
        let f = StravaFile(r, plan: plan)
        XCTAssertFalse(f.hasMap)
        XCTAssertEqual(f.distance, 2000)
        let xml = String(decoding: f.tcx(), as: UTF8.self)
        XCTAssertFalse(xml.contains("<Position>"))
        XCTAssertEqual(xml.components(separatedBy: "<Lap ").count - 1, 5)
    }

    func testIndoorUsesARoughPlaceFromTheRecording() {
        var (r, plan) = make { _ in }
        r.locations = [.init(t: 3, latitude: 52, longitude: 5, accuracy: 900, speed: -1, course: -1, altitude: 0),
                       .init(t: 9, latitude: 53.21, longitude: 5.81, accuracy: 65, speed: -1, course: -1, altitude: 0)]
        plan = WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration)
        let f = StravaFile(r, plan: plan)
        XCTAssertEqual(f.points.first?.latitude ?? 0, 53.21, accuracy: 1e-6)
    }

    func testOutdoorKeepsTheMeasuredRoute() {
        let (r, plan) = make { $0.venue = .outdoor }
        let f = StravaFile(r, plan: plan, line: line)
        XCTAssertFalse(f.isDrawn)
        XCTAssertEqual(f.points.first?.latitude, plan.route.first?.latitude)
        XCTAssertEqual(f.laps.count, plan.pieces.count)
        XCTAssertEqual(f.distance, 2000, accuracy: 200)
    }

    func testOwnLapCountReplacesTheMeasuredLaps() {
        let (r, plan) = make { _ in }
        let f = StravaFile(r, plan: plan, lapDurations: Array(repeating: 40, count: 6), line: line)
        XCTAssertEqual(f.laps.count, 6)
        XCTAssertEqual(f.distance, 2400)
        XCTAssertLessThanOrEqual(f.laps.last!.end, f.duration + 0.001)
    }

    func testFileHasLapsTimesAndHeartRate() {
        var (r, plan) = make { _ in }
        r.heartRates = [(t: 10, bpm: 140), (t: 60, bpm: 160)]
        plan = WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration)
        let xml = String(decoding: StravaFile(r, plan: plan, line: line).tcx(), as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "<Lap ").count - 1, 5)
        XCTAssertEqual(xml.components(separatedBy: "</Lap>").count - 1, 5)
        XCTAssertTrue(xml.contains("<Id>2026-12-23T"))
        XCTAssertTrue(xml.contains("<LatitudeDegrees>53.2"))
        XCTAssertTrue(xml.contains("<HeartRateBpm><Value>140</Value>"))
        XCTAssertNotNil(try? XMLDocument(data: Data(xml.utf8)))
    }
}
