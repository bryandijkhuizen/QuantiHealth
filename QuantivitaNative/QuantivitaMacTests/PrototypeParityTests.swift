import XCTest

/// The Mac app must calculate what the design prototype calculates. Fixtures/PrototypeExpectations.json holds
/// the prototype's own results for the sample log, exported by Scripts/export_mac_sample.js.
final class PrototypeParityTests: XCTestCase {
    private struct Expected: Decodable {
        var period: PeriodE
        var insights: [InsightE]
        var sports: [SportE]
        var hours: [HoursE]
        var running: RunningE

        struct PeriodE: Decodable { var s: Day, e: Day, ps: Day?, pe: Day?, prev: String?, unit: String }
        struct InsightE: Decodable { var sp: String, sc: Int, h: String, ev: String, to: String, lk: String }
        struct SportE: Decodable { var sport: String, value: String, delta: String, sessions: Int, time: String, spark: [Double] }
        struct HoursE: Decodable { var a: Day, b: Day, part: Bool, lab: String, long: String, n: Int, h: [Double] }
        struct RunningE: Decodable {
            var kpi: [[String]]?
            var volume: [Volume]
            var zones: [Double]
            var best: [Best]
            struct Volume: Decodable { var a: Day, b: Day, part: Bool, lab: String, v: Double, n: Int }
            struct Best: Decodable { var n: Double, t: Double?, id: Int?, rec: Bool? }
        }
    }

    private var sample: Dashboard!
    private var expected: [String: Expected] = [:]

    override func setUpWithError() throws {
        let bundle = Bundle(for: Self.self)
        sample = try Dashboard.loadSample(from: XCTUnwrap(bundle.url(forResource: "SampleTraining", withExtension: "json")))
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: XCTUnwrap(bundle.url(forResource: "PrototypeExpectations", withExtension: "json")))) as! [String: Any]
        for key in PeriodKey.long {
            expected[key.rawValue] = try JSONDecoder().decode(Expected.self, from: JSONSerialization.data(withJSONObject: raw[key.rawValue]!))
        }
    }

    private func text(_ d: Delta?) -> String {
        guard let d else { return "" }
        return (d.direction.map { "[\($0.rawValue)]" } ?? "") + d.text
    }

    func testPeriods() {
        for key in PeriodKey.long {
            let p = Period.make(key, data: sample.data), e = expected[key.rawValue]!.period
            XCTAssertEqual([p.start, p.end], [e.s, e.e], key.rawValue)
            XCTAssertEqual(p.previousStart, e.ps, key.rawValue)
            XCTAssertEqual(p.previousEnd, e.pe, key.rawValue)
            XCTAssertEqual(p.previousLabel, e.prev, key.rawValue)
            XCTAssertEqual(p.unit.rawValue, e.unit, key.rawValue)
        }
    }

    func testInsightsMatchPrototype() {
        for key in PeriodKey.long {
            let got = Insights.all(sample.data, Period.make(key, data: sample.data))
            // The strength insights went to Progressa, with the strength page.
            let want = expected[key.rawValue]!.insights.filter { $0.sp != Sport.strength.rawValue }
            XCTAssertEqual(got.map(\.headline), want.map(\.h), "headlines, \(key.rawValue)")
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.evidence, w.ev, key.rawValue)
                XCTAssertEqual(g.sport.rawValue, w.sp)
                XCTAssertEqual(g.score, w.sc)
                XCTAssertEqual(g.target, w.to)
                XCTAssertEqual(g.linkLabel, w.lk)
            }
        }
    }

    func testSportCardsMatchPrototype() {
        let data = sample.data
        for key in PeriodKey.long {
            let p = Period.make(key, data: data)
            for e in expected[key.rawValue]!.sports {
                let sport = Sport(rawValue: e.sport)!, ws = data.current(sport, p)
                let amount: (DashWorkout) -> Double? = sport == .strength ? { $0.volumeKg } : { $0.distanceKm }
                let total = Stats.sum(ws, amount)
                XCTAssertEqual(sport == .strength ? Fmt.num(total) : Fmt.km(total), e.value, "\(e.sport) \(key.rawValue)")
                XCTAssertEqual(text(data.delta({ Stats.sum($0, amount) }, sport: sport, period: p, compare: true)), e.delta, "\(e.sport) \(key.rawValue)")
                XCTAssertEqual(ws.count, e.sessions)
                XCTAssertEqual(Fmt.hm(Stats.seconds(ws)), e.time)
                let spark = data.buckets(ws, p, unit: p.unit).map { Stats.sum($0.workouts, amount) }
                XCTAssertEqual(spark.count, e.spark.count)
                for (a, b) in zip(spark, e.spark) { XCTAssertEqual(a, b, accuracy: 1e-6) }
            }
        }
    }

    func testTrainingHoursPerWeekMatchPrototype() {
        let data = sample.data
        for key in PeriodKey.long {
            let p = Period.make(key, data: data)
            let got = data.buckets(data.current(nil, p), p, unit: .week), want = expected[key.rawValue]!.hours
            XCTAssertEqual(got.count, want.count, key.rawValue)
            for (g, w) in zip(got, want) {
                XCTAssertEqual([g.start, g.end, g.workouts.count], [w.a, w.b, w.n])
                XCTAssertEqual(g.partial, w.part, g.longLabel)
                XCTAssertEqual(g.label, w.lab)
                XCTAssertEqual(g.longLabel, w.long)
                // The prototype has four sports; swimming was added later and is not in the sample.
                for (i, sport) in Sport.allCases.enumerated() where i < w.h.count {
                    XCTAssertEqual(Stats.seconds(g.workouts.filter { $0.sport == sport }) / 3600, w.h[i], accuracy: 1e-9)
                }
            }
        }
    }

    func testRunningPageMatchesPrototype() throws {
        let data = sample.data
        for key in PeriodKey.long {
            let p = Period.make(key, data: data), e = expected[key.rawValue]!.running, ws = data.current(.running, p)
            let kpi = try XCTUnwrap(e.kpi)
            func d(_ f: @escaping ([DashWorkout]) -> Double?, _ kind: DeltaKind = .amount) -> String {
                text(data.delta(f, sport: .running, period: p, kind: kind, compare: true))
            }
            XCTAssertEqual([Fmt.km(Stats.distance(ws)), d { Stats.distance($0) }], kpi[0], key.rawValue)
            XCTAssertEqual([String(ws.count), d({ Double($0.count) }, .count)], kpi[1], key.rawValue)
            XCTAssertEqual([Fmt.hm(Stats.seconds(ws)), d { Stats.seconds($0) }], kpi[2], key.rawValue)
            XCTAssertEqual([Fmt.mmss(Stats.pace(ws)!), d(Stats.pace, .pace)], kpi[3], key.rawValue)
            XCTAssertEqual([Stats.heartRate(ws).map { String(Fmt.roundInt($0)) } ?? "No data", d(Stats.heartRate, .heartRate)], kpi[4], key.rawValue)

            let volume = data.buckets(ws, p, unit: p.unit)
            XCTAssertEqual(volume.count, e.volume.count)
            for (g, w) in zip(volume, e.volume) {
                XCTAssertEqual([g.start, g.end, g.workouts.count], [w.a, w.b, w.n])
                XCTAssertEqual(g.partial, w.part)
                XCTAssertEqual(g.label, w.lab)
                XCTAssertEqual(Stats.distance(g.workouts), w.v, accuracy: 1e-6)
            }
            XCTAssertEqual(Stats.zoneSeconds(ws), e.zones, key.rawValue)

            let all = data.log.filter { $0.sport == .running }
            for b in e.best {
                let half = b.n > 21
                let got = half ? BestEfforts.bestHalfMarathon(ws) : BestEfforts.best(ws, km: Int(b.n))
                let ever = half ? BestEfforts.bestHalfMarathon(all) : BestEfforts.best(all, km: Int(b.n))
                XCTAssertEqual(got?.seconds, b.t, "\(b.n) km, \(key.rawValue)")
                XCTAssertEqual(got?.workout.id, b.id.map(String.init))
                if let got, let rec = b.rec { XCTAssertEqual(ever?.seconds == got.seconds, rec) }
            }
        }
    }
}
