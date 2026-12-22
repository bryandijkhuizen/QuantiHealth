import SwiftUI
import VitaskateKit
import VitaskateUI
import ScreensA
import ScreensB
import ScreensC

/// Getallen en datums zoals de schermen ze tonen.
enum Show {
    static func one(_ v: Double) -> String { N1(v) }
    static func km(_ meters: Double) -> String { one(meters / 1000) }
    /// Rondetijd: 43.8, of 1:05.6 vanaf een minuut.
    static func lap(_ s: Double) -> String {
        guard s >= 60 else { return one(s) }
        let tenths = Int((s * 10).rounded())
        return "\(tenths / 600):" + String(format: "%02d", tenths / 10 % 60) + one(Double(tenths % 10) / 10).dropFirst()
    }
    static func clock(_ s: Double) -> String { Format.clock(s) }
    static func speed(_ ms: Double) -> String { one(ms * 3.6) }
    static func day(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? L("Today") : d.formatted(Date.FormatStyle(locale: vsLocale).weekday(.abbreviated).day().month(.abbreviated))
    }
    /// Tuesday 22 December, zonder komma, zoals in het ontwerp.
    static func today() -> String {
        Date.now.formatted(Date.FormatStyle(locale: vsLocale).weekday(.wide)) + " " + Date.now.formatted(Date.FormatStyle(locale: vsLocale).day().month(.wide))
    }
    static func time(_ d: Date) -> String { d.formatted(Date.FormatStyle(locale: vsLocale).hour().minute()) }
    static func meters(_ m: Double) -> String { Int(m).formatted() }
    /// Drie ronde waarden voor de as van een grafiek, van laag naar hoog.
    static func ticks(_ values: [Double]) -> [Double] {
        guard let lo = values.min(), let hi = values.max() else { return [0, 1, 2] }
        let step = max(1, ((hi - lo) / 2).rounded(.up))
        let base = (lo / step).rounded(.down) * step
        return [base, base + step, base + 2 * step]
    }
}

extension Library {
    func place(_ s: SessionSummary) -> String {
        rinkName(s.id) ?? (s.isTour ? L("Long stretch") : (s.venue == .indoor ? L("Indoor rink") : L("Outdoor rink")))
    }

    // MARK: Skate

    func mainModel() -> MainModel {
        var m = MainModel()
        let all = season(sport), km = all.reduce(0) { $0 + $1.distance } / 1000
        m.date = Show.today()
        m.sport = sport == .ice ? 0 : 1
        m.seasonLabel = sport == .ice ? L("Ice season") : L("Inline season")
        m.km = Show.one(km)
        m.goal = Show.meters(goal(sport))
        m.progress = min(1, km / goal(sport))
        m.b = "\(all.count)"
        if sport == .ice {
            m.a = "\(all.reduce(0) { $0 + $1.laps.count })"; m.aName = L("Laps")
            m.c = all.compactMap(\.bestLap).min().map(Show.lap) ?? "–"; m.cName = L("Best lap (s)")
        } else {
            let moving = all.reduce(0) { $0 + $1.movingTime }
            m.a = moving > 0 ? Show.speed(km * 1000 / moving) : "–"; m.aName = L("Average km/h")
            m.c = all.map(\.distance).max().map(Show.km) ?? "–"; m.cName = L("Longest (km)")
        }
        if let r = rink(for: sport) {
            m.place = r.name
            m.placeInfo = L("%@ m rink, first tap sets the line", Show.meters(r.length))
            m.primary = L("Start counting laps")
        } else if sport == .ice {
            m.place = L("Add a rink"); m.placeInfo = L("Length and indoor or outdoor"); m.primary = L("Start counting laps")
        } else {
            m.place = L("Free route"); m.placeInfo = L("GPS, no lap line needed"); m.primary = L("Start a tour")
        }
        if let last = sessions.first(where: { $0.sport == sport }) {
            m.lastWhen = Show.day(last.start)
            if last.isTour {
                m.last = L("%@, %@ km in %@", place(last), Show.km(last.distance), Show.clock(last.movingTime))
                m.lastNote = last.averageSpeed.map { L("Average %@ km/h", Show.speed($0)) } ?? ""
            } else {
                m.last = L("%@ laps, %@ km in %@", "\(last.laps.count)", Show.km(last.distance), Show.clock(last.duration))
                m.lastNote = last.averageLap.map { L("Average lap %@ s", Show.lap($0)) } ?? ""
            }
        } else {
            m.lastWhen = ""; m.last = L("No session yet"); m.lastNote = ""
        }
        return m
    }

    // MARK: Sessions

    func sessionsModel(filter: Int) -> (SessionsModel, [[SessionSummary]]) {
        let shown = sessions.filter { filter == 0 || ($0.sport == .ice) == (filter == 1) }
        let months = Dictionary(grouping: shown) { Calendar.current.dateComponents([.year, .month], from: $0.start) }
        let keys = months.keys.sorted { ($0.year ?? 0, $0.month ?? 0) > ($1.year ?? 0, $1.month ?? 0) }
        var m = SessionsModel(), index: [[SessionSummary]] = []
        m.filter = filter
        m.groups = keys.map { key in
            let list = months[key]!.sorted { $0.start > $1.start }
            index.append(list)
            let ice = list.filter { $0.sport == .ice }.reduce(0) { $0 + $1.distance }
            let inline = list.filter { $0.sport == .inline }.reduce(0) { $0 + $1.distance }
            var parts: [String] = []
            if ice > 0 { parts.append(L("%@ km on ice", Show.km(ice))) }
            if inline > 0 { parts.append(L("%@ km inline", Show.km(inline))) }
            let name = (Calendar.current.date(from: key) ?? .now).formatted(Date.FormatStyle(locale: vsLocale).month(.wide))
            return .init(name.prefix(1).uppercased() + name.dropFirst(), parts.joined(separator: ", "), list.map { s in
                s.isTour
                    ? .init(place(s), Show.day(s.start), L("%@ km", Show.km(s.distance)), s.averageSpeed.map { L("%@ km/h", Show.speed($0)) } ?? "")
                    : .init(place(s), Show.day(s.start) + ", " + L("%@ laps", "\(s.laps.count)"), L("%@ km", Show.km(s.distance)),
                            s.averageLap.map { L("%@ s", Show.lap($0)) } ?? "")
            })
        }
        return (m, index)
    }

    // MARK: Eén sessie

    func subtitle(_ s: SessionSummary, lead: String) -> String {
        lead + ", " + s.start.formatted(Date.FormatStyle(locale: vsLocale).weekday(.abbreviated).day().month(.abbreviated)) + ", "
            + L("%@ to %@", Show.time(s.start), Show.time(s.start.addingTimeInterval(s.duration)))
    }

    func summaryModel(_ s: SessionSummary, selected: Int?) -> SummaryModel {
        var m = SummaryModel()
        let times = s.lapTimes
        m.title = L("%@ laps", "\(times.count)")
        m.subtitle = subtitle(s, lead: place(s))
        m.stats = [StatB("Distance", Show.km(s.distance), "km"), StatB("Time", Show.clock(s.duration)),
                   StatB("Best lap", s.bestLap.map(Show.lap) ?? "–", "s")]
        m.records = nil
        m.estimated = s.laps.contains { $0.isEstimate }
        m.lapTimes = times
        m.selected = min(max(0, selected ?? (times.indices.min { times[$0] < times[$1] } ?? 0)), max(0, times.count - 1))
        m.averageLap = s.averageLap ?? 0
        m.ticks = Show.ticks(times)
        m.rhythm = [StatB("Average lap", s.averageLap.map(Show.lap) ?? "–", "s"),
                    StatB("Average speed", s.averageSpeed.map(Show.speed) ?? "–", "km/h")]
        m.rhythmNote = s.manualLaps != nil ? L("You gave the number of laps yourself, so every lap has the same time.") : nil
        let open = s.laps.indices.filter { s.laps[$0].suggestedSplit != nil && !isHandled(s.id, lap: $0) }
        m.checkNote = open.first.map { L("Lap %@ looks like two laps", "\($0 + 1)") }
        m.gear = nil
        m.savedToHealth = SessionStore.health(s.id) == .saved || SessionStore.health(s.id) == .otherDevice
        m.inQuantivita = m.savedToHealth
        return m
    }

    func tourModel(_ s: SessionSummary) -> TourSummaryModel {
        var m = TourSummaryModel()
        m.title = place(s)
        m.subtitle = subtitle(s, lead: s.sport == .ice ? L("Ice") : L("Inline"))
        m.stats = [StatB("Distance", Show.km(s.distance), "km"), StatB("Moving", Show.clock(s.movingTime)),
                   StatB("Average", s.averageSpeed.map(Show.speed) ?? "–", "km/h")]
        m.speeds = s.speeds.isEmpty ? [0, 0] : s.speeds
        m.top = Show.one(s.speeds.max() ?? 0)
        m.ticks = Show.ticks(s.speeds)
        m.distance = Show.km(s.distance)
        m.splits = s.splits.map {
            .init(L("%@ – %@ km", Show.meters($0.from / 1000), Show.meters(($0.to / 1000).rounded(.up))), Show.clock($0.movingTime),
                  $0.movingTime > 0 ? Show.speed(($0.to - $0.from) / $0.movingTime) : "–")
        }
        m.extras = [StatB("Stops", Show.clock(max(0, s.duration - s.movingTime)), "min")]
        // De route in het vak van 326 bij 220 uit het ontwerp, met 30 punten rand.
        let lat = s.route.map { $0[0] }, lon = s.route.map { $0[1] }
        if let a = lat.min(), let b = lat.max(), let c = lon.min(), let d = lon.max(), s.route.count > 1 {
            let k = cos((a + b) / 2 * .pi / 180)
            let w = max(1e-9, (d - c) * k), h = max(1e-9, b - a), scale = min(266 / w, 160 / h)
            func pt(_ p: [Double]) -> CGPoint {
                CGPoint(x: 163 + ((p[1] - c) * k - w / 2) * scale, y: 110 - ((p[0] - a) - h / 2) * scale)
            }
            let pts = s.route.map(pt)
            m.route = "M" + pts.map { String(format: "%.1f %.1f", $0.x, $0.y) }.joined(separator: "L")
            m.routeStart = pts[0]; m.routeEnd = pts[pts.count - 1]
        } else {
            m.route = "M163 110"; m.routeStart = CGPoint(x: 163, y: 110); m.routeEnd = m.routeStart
        }
        return m
    }

    // Controle van rondes (RO-6, RO-7): alleen hier bewaard, Apple Gezondheid blijft zoals het is (KO-25).
    func isHandled(_ id: UUID, lap: Int) -> Bool {
        (UserDefaults.standard.array(forKey: "kept." + id.uuidString) as? [Int] ?? []).contains(lap)
    }
    func keep(_ id: UUID, lap: Int) {
        let key = "kept." + id.uuidString
        UserDefaults.standard.set((UserDefaults.standard.array(forKey: key) as? [Int] ?? []) + [lap], forKey: key)
        objectWillChange.send()
    }

    func fixModel(_ s: SessionSummary) -> (FixLapsModel, Int?) {
        var m = FixLapsModel()
        let open = s.laps.indices.first { s.laps[$0].suggestedSplit != nil && !isHandled(s.id, lap: $0) }
        let fastest = s.laps.indices.min { s.laps[$0].duration < s.laps[$1].duration }
        m.rows = s.laps.indices.map { i in
            let l = s.laps[i]
            if i == open { return .init("\(i + 1)", Show.lap(l.duration), L("Looks like two laps"), .warn, ask: true) }
            if i == fastest { return .init("\(i + 1)", Show.lap(l.duration), L("Fastest"), .good) }
            return .init("\(i + 1)", Show.lap(l.duration), l.hasPause ? L("With a pause") : "")
        }
        m.status = open == nil ? L("%@ laps, %@ km. All checked.", "\(s.laps.count)", Show.km(s.distance))
                               : L("%@ laps, %@ km. One lap needs a look.", "\(s.laps.count)", Show.km(s.distance))
        m.canUndo = false
        return (m, open)
    }

    /// Splitst een ronde in tweeën. Alleen in Vitaskate.
    func split(_ id: UUID, lap: Int) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), sessions[i].laps.indices.contains(lap) else { return }
        var half = sessions[i].laps[lap]
        half.duration /= 2; half.suggestedSplit = nil; half.isEstimate = true
        sessions[i].laps.replaceSubrange(lap...lap, with: [half, half])
        sessions[i].distance = Double(sessions[i].laps.count) * sessions[i].lapLength
        let key = "split." + id.uuidString
        UserDefaults.standard.set((UserDefaults.standard.array(forKey: key) as? [Int] ?? []) + [lap], forKey: key)
        saveCache()
    }

    // MARK: Voortgang

    func progressModel() -> ProgressModel? {
        let mine = sessions.filter { $0.sport == sport && (sport == .ice ? $0.averageLap != nil : $0.averageSpeed != nil) }
        guard mine.count >= 3 else { return nil }
        let last = Array(mine.prefix(8).reversed())
        var m = ProgressModel()
        m.sport = sport == .ice ? 0 : 1
        m.range = L("Last %@ sessions", "\(last.count)")
        m.values = last.map { sport == .ice ? $0.averageLap! : $0.averageSpeed! * 3.6 }
        let low = Show.ticks(m.values)
        m.ticks = sport == .ice ? low : low.reversed()
        m.from = last[0].start.formatted(Date.FormatStyle(locale: vsLocale).month(.abbreviated)); m.to = L("Today")
        let now = m.values.last!, first = m.values[0], month = last[0].start.formatted(Date.FormatStyle(locale: vsLocale).month(.wide))
        m.value = sport == .ice ? Show.lap(now) : Show.one(now)
        if sport == .ice {
            m.heading = "Average lap"
            m.note = now <= first ? L("s, %@ s faster than in %@", Show.one(first - now), month) : L("s, %@ s slower than in %@", Show.one(now - first), month)
            m.records = [1, 5, 10, 25].compactMap { n in
                var best: (Double, SessionSummary)?
                for s in mine where s.laps.count >= n && s.manualLaps == nil {
                    let t = s.lapTimes
                    for i in 0...(t.count - n) {
                        let sum = t[i..<(i + n)].reduce(0, +)
                        if best == nil || sum < best!.0 { best = (sum, s) }
                    }
                }
                guard let (time, s) = best else { return nil }
                let sub = L("%@ m", Show.meters(Double(n) * s.lapLength)) + ", " + Show.day(s.start).lowercased()
                    + (s.laps.contains { $0.isEstimate } ? ", " + L("estimate") : "")
                return .init(n == 1 ? L("1 lap") : L("%@ laps", "\(n)"), sub, Show.lap(time), isNew: Calendar.current.isDateInToday(s.start))
            }
        } else {
            m.heading = "Average speed"
            m.note = now >= first ? L("km/h, %@ km/h faster than in %@", Show.one(now - first), month) : L("km/h, %@ km/h slower than in %@", Show.one(first - now), month)
            m.records = mine.max { $0.distance < $1.distance }.map {
                [.init(L("Longest tour"), Show.day($0.start), L("%@ km", Show.km($0.distance)), isNew: Calendar.current.isDateInToday($0.start))]
            } ?? []
        }
        return m
    }

    func emptyProgressModel() -> EmptyProgressModel {
        var m = EmptyProgressModel()
        let n = sessions.filter { $0.sport == sport }.count, left = max(1, 3 - n)
        m.title = left == 1 ? L("One session to go") : (left == 2 ? L("Two sessions to go") : L("Three sessions to go"))
        m.text = n == 0 ? L("After three sessions you see your average lap and speed over time.")
            : L("After three sessions you see your average lap and speed over time. You have %@ now.", "\(n)")
        return m
    }

    // MARK: Banen

    func rinksModel() -> RinksModel {
        var m = RinksModel()
        m.rinks = rinks.map { r in
            let best = sessions.filter { rinkName($0.id) == r.name }.compactMap(\.bestLap).min()
            return .init(r.name, r.indoor ? L("Indoor, %@ m", Show.meters(r.length)) : L("Outdoor, %@ m", Show.meters(r.length)),
                         best: best.map { L("%@ s", Show.lap($0)) } ?? "–", hasLine: true)
        }
        m.routes = []
        return m
    }
}
