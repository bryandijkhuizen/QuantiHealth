import Foundation

/// One observation: a conclusion, the numbers it rests on, and the chart that shows it.
/// Insights describe what the data shows. They claim no cause, predict no injury and give no medical advice.
struct Insight: Equatable, Identifiable {
    var sport: Sport
    /// Higher is more important.
    var score: Int
    var headline: String
    var evidence: String
    /// Rests on a calculated value, such as an estimated 1RM.
    var estimate = false
    /// The chart or table on the sport page that shows it.
    var target: String
    var linkLabel: String

    var id: String { "\(sport.rawValue)-\(score)" }
}

enum Insights {
    /// The lift that gets its own "flat for weeks" check.
    static let mainLift = "Bench press"

    /// Every insight for a period, most important first.
    /// `page` and `filters` describe a sport page with an active filter (indoor, ice): that filter then applies to that sport.
    static func all(_ data: TrainingData, _ p: Period, page: Sport? = nil, filters: [Sport: (DashWorkout) -> Bool] = [:]) -> [Insight] {
        let fmt = data.fmt
        let asOf = data.asOf
        func keep(_ s: Sport) -> ((DashWorkout) -> Bool)? { page == s ? filters[s] : nil }
        func inn(_ s: Sport, _ a: Day, _ b: Day) -> [DashWorkout] { data.workouts(s, from: a, to: b, where: keep(s)) }
        func cur(_ s: Sport) -> [DashWorkout] { inn(s, p.start, p.end) }
        func avg(_ ws: [DashWorkout], _ f: (DashWorkout) -> Double?) -> Double { ws.isEmpty ? .nan : Stats.sum(ws, f) / Double(ws.count) }
        var out: [Insight] = []

        // Easy runs: same pace at a different heart rate, or faster at the same heart rate.
        do {
            let late = (asOf - 29, asOf)
            let early = p.key == .days30 ? (asOf - 59, asOf - 30) : (p.start, p.start + 29)
            func easy(_ r: (Day, Day)) -> [DashWorkout] { inn(.running, r.0, r.1).filter { $0.runKind == .easy && $0.heartRate != nil } }
            let a = easy(early), b = easy(late)
            if a.count >= 3, b.count >= 3, let pa = Stats.pace(a), let pb = Stats.pace(b),
               let hra = Stats.heartRate(a), let hrb = Stats.heartRate(b) {
                let ha = Fmt.roundInt(hra), hb = Fmt.roundInt(hrb)
                let same = abs(pa - pb) < 8
                let evidence = same
                    ? "Easy runs around \(Fmt.mmss((pa + pb) / 2)) /km averaged \(ha) bpm from \(fmt.span(early.0, early.1)) and \(hb) bpm from \(fmt.span(late.0, late.1))."
                    : "Easy runs went from \(Fmt.mmss(pa)) /km at \(ha) bpm (\(fmt.span(early.0, early.1))) to \(Fmt.mmss(pb)) /km at \(hb) bpm (\(fmt.span(late.0, late.1)))."
                var headline: String?
                if same {
                    headline = hb <= ha - 3 ? "You run the same pace at a lower heart rate."
                        : hb >= ha + 3 ? "You run the same pace at a higher heart rate." : nil
                } else if pb < pa {
                    headline = hb <= ha - 3 ? "Your easy runs are faster, at a lower heart rate."
                        : hb <= ha + 2 ? "Your easy runs are faster at a similar heart rate." : nil
                }
                if let headline {
                    out.append(Insight(sport: .running, score: 90, headline: headline, evidence: evidence, target: "pace", linkLabel: "See pace per run"))
                }
            }
        }

        // A best time over 5, 10 or 1 km that falls in this period.
        do {
            let before = inn(.running, data.trackingStart, p.start - 1)
            for (n, label) in [(5, "5 km"), (10, "10 km"), (1, "1 km")] {
                guard let c = BestEfforts.best(cur(.running), km: n), let b = BestEfforts.best(before, km: n), c.seconds < b.seconds else { continue }
                out.append(Insight(sport: .running, score: 80, headline: "Your fastest \(label) so far falls in this period.",
                                   evidence: "\(Fmt.clock(c.seconds)) on \(fmt.date(c.workout.day)), \(Fmt.mmss(b.seconds - c.seconds)) faster than your previous best on \(fmt.date(b.workout.day)).",
                                   target: "best", linkLabel: "See best times"))
                break
            }
        }

        // The long run growing faster than weekly volume, over the last 4 full weeks against the 4 before.
        do {
            let m = DayMath.weekStart(asOf) - 1
            let recent = inn(.running, m - 27, m), earlier = inn(.running, m - 55, m - 28)
            func longest(_ ws: [DashWorkout], from base: Day) -> Double {
                (0..<4).map { i in ws.filter { ($0.day - base) / 7 == i }.map { $0.distanceKm ?? 0 }.max() ?? 0 }.reduce(0, +) / 4
            }
            let la = longest(recent, from: m - 27), lb = longest(earlier, from: m - 55)
            let va = Stats.distance(recent) / 4, vb = Stats.distance(earlier) / 4
            let lastWeek = inn(.running, m - 6, m)
            let share = lastWeek.isEmpty ? 0 : Fmt.roundInt((lastWeek.map { $0.distanceKm ?? 0 }.max() ?? 0) / Stats.distance(lastWeek) * 100)
            if m - 55 >= data.trackingStart, la / lb - va / vb > 0.05, la > lb {
                out.append(Insight(sport: .running, score: 70, headline: "Your long run is growing faster than your weekly volume.",
                                   evidence: "Over the last 4 full weeks it went from \(Fmt.num(lb, 1)) to \(Fmt.num(la, 1)) km on average, and weekly distance from \(Fmt.num(vb, 1)) to \(Fmt.num(va, 1)) km. It was \(share)% of last week’s distance.",
                                   target: "volume", linkLabel: "See volume"))
            }
        }

        // Quiet running weeks: under 45% of the middle week.
        do {
            let weeks = data.buckets(cur(.running), p, unit: .week).filter { !$0.partial }.map { ($0, Stats.distance($0.workouts)) }
            let sorted = weeks.map(\.1).sorted()
            if !sorted.isEmpty {
                let middle = sorted[sorted.count >> 1]
                let quiet = weeks.filter { $0.1 < middle * 0.45 }
                if let last = quiet.last {
                    let many = quiet.count > 1
                    out.append(Insight(sport: .running, score: 50,
                                       headline: many ? "You had \(quiet.count) quiet running weeks." : "You had one quiet running week.",
                                       evidence: "\(many ? "The latest, the week of " : "The week of ")\(fmt.date(last.0.start))\(many ? "," : "") had \(last.1 > 0 ? Fmt.num(last.1, 1) + " km" : "no runs"). Your middle week in this period is \(Fmt.num(middle, 1)) km.",
                                       target: "volume", linkLabel: "See volume"))
                }
            }
        }

        // The main lift staying within 2 kg for 4 weeks or more.
        do {
            let lifts = data.log.compactMap { w -> (Day, Double)? in
                guard w.sport == .strength, w.day >= p.start, let rm = w.estimatedMax(of: mainLift), rm > 0 else { return nil }
                return (w.day, rm)
            }
            var count = 0, lo = 1e9, hi = 0.0
            for (_, rm) in lifts {
                let l = min(lo, rm), h = max(hi, rm)
                if h - l > 2 { break }
                lo = l; hi = h; count += 1
            }
            let weeks = count > 0 ? (lifts[0].0 - lifts[count - 1].0) / 7 : 0
            if weeks >= 4 {
                out.append(Insight(sport: .strength, score: 75, headline: "\(mainLift) has been flat for \(weeks) weeks.",
                                   evidence: "Estimated 1RM stayed between \(Fmt.plain(lo)) and \(Fmt.plain(hi)) kg from \(fmt.span(lifts[count - 1].0, lifts[0].0)).",
                                   estimate: true, target: "rm", linkLabel: "See estimated 1RM"))
            }
        }

        // Best laps on ice getting quicker: first three sessions against the last three.
        do {
            let ice = cur(.skating).filter { $0.onIce == true && $0.bestLapSeconds != nil }
            if ice.count >= 6 {
                let newest = avg(Array(ice.prefix(3))) { $0.bestLapSeconds }, oldest = avg(Array(ice.suffix(3))) { $0.bestLapSeconds }
                if oldest - newest >= 0.4 {
                    out.append(Insight(sport: .skating, score: 60, headline: "Your best laps on ice are getting quicker.",
                                       evidence: "The best lap averaged \(Fmt.num(oldest, 1)) s in your first three sessions of this period and \(Fmt.num(newest, 1)) s in the last three.",
                                       target: "best", linkLabel: "See best laps"))
                }
            }
        }

        // The exercise whose estimated 1RM rose the most (over 3%, with at least 4 sessions).
        do {
            let sessions = cur(.strength)
            var names: [String] = []
            for w in sessions { for e in w.exercises ?? [] where e.name != mainLift && !names.contains(e.name) { names.append(e.name) } }
            var top: (name: String, first: (Day, Double), last: (Day, Double), rise: Double)?
            for name in names {
                let history = sessions.compactMap { w in w.estimatedMax(of: name).map { (w.day, $0) } }
                guard history.count >= 4, let newest = history.first, let oldest = history.last, oldest.1 > 0 else { continue }
                let rise = newest.1 / oldest.1 - 1
                if top == nil || rise > top!.rise { top = (name, oldest, newest, rise) }
            }
            if let t = top, t.rise > 0.03 {
                out.append(Insight(sport: .strength, score: 55, headline: "\(t.name) went up the most.",
                                   evidence: "Estimated 1RM went from \(Fmt.plain(t.first.1)) kg on \(fmt.date(t.first.0)) to \(Fmt.plain(t.last.1)) kg on \(fmt.date(t.last.0)).",
                                   estimate: true, target: "lifts", linkLabel: "See exercises"))
            }
        }

        // Weeks with fewer than two strength sessions.
        do {
            let weeks = data.buckets(cur(.strength), p, unit: .week).filter { !$0.partial }
            let thin = weeks.filter { $0.workouts.count < 2 }
            if weeks.count > 3, let last = thin.last, Double(thin.count) <= Double(weeks.count) / 2 {
                out.append(Insight(sport: .strength, score: 45, headline: "You trained strength less than twice in \(Fmt.plural(thin.count, "week")).",
                                   evidence: "That is \(thin.count) of the \(weeks.count) full weeks in this period. The latest was the week of \(fmt.date(last.start)).",
                                   target: "muscle", linkLabel: "See sets per muscle group"))
            }
        }

        // Cycling: only indoors lately, indoor power going up, one ride dominating the distance.
        do {
            let rides = cur(.cycling), indoor = rides.filter { $0.indoor == true }
            if !(page == .cycling && filters[.cycling] != nil) {
                if let lastOutdoor = data.log.first(where: { $0.sport == .cycling && $0.indoor != true }) {
                    let since = data.log.filter { $0.sport == .cycling && $0.day > lastOutdoor.day }.count
                    if since >= 4, !rides.isEmpty {
                        out.append(Insight(sport: .cycling, score: 58, headline: "You have only cycled indoors lately.",
                                           evidence: "Your last outdoor ride was on \(fmt.date(lastOutdoor.day)). The \(since) rides since then were indoors.",
                                           target: "volume", linkLabel: "See indoor and outdoor distance"))
                    }
                }
            }
            if indoor.count >= 6 {
                let first = Array(indoor.suffix(3)), last = Array(indoor.prefix(3))
                let pa = avg(first) { $0.powerWatts }, pb = avg(last) { $0.powerWatts }
                let ha = avg(first) { $0.heartRate }, hb = avg(last) { $0.heartRate }
                if pb - pa >= 4 {
                    out.append(Insight(sport: .cycling, score: 65,
                                       headline: hb <= ha + 2 ? "You ride with more power at a similar heart rate." : "Your indoor power went up.",
                                       evidence: "Average power went from \(Fmt.roundInt(pa)) W at \(Fmt.roundInt(ha)) bpm in your first three indoor rides of this period to \(Fmt.roundInt(pb)) W at \(Fmt.roundInt(hb)) bpm in the last three.",
                                       target: "pace", linkLabel: "See power per ride"))
                }
            }
            if rides.count >= 4 {
                let total = Stats.distance(rides)
                var longest = rides[0]
                for r in rides where (r.distanceKm ?? 0) > (longest.distanceKm ?? 0) { longest = r }
                let km = longest.distanceKm ?? 0
                if total > 0, km / total > 0.18 {
                    out.append(Insight(sport: .cycling, score: 40, headline: "One ride makes up a large part of your distance.",
                                       evidence: "\(longest.title) on \(fmt.date(longest.day)) was \(Fmt.num(km, 1)) km, \(Fmt.roundInt(km / total * 100))% of the \(Fmt.km(total)) km in this period.",
                                       target: "rides", linkLabel: "See all rides"))
                }
            }
        }

        return out.enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }.map(\.element)
    }

    /// At most three for a sport page.
    static func forSport(_ sport: Sport, _ data: TrainingData, _ p: Period, filter: ((DashWorkout) -> Bool)? = nil) -> [Insight] {
        let filters = filter.map { [sport: $0] } ?? [:]
        return Array(all(data, p, page: sport, filters: filters).filter { $0.sport == sport }.prefix(3))
    }

    /// At most three for Overview: first the most important one of each sport, then the next most important.
    static func forOverview(_ data: TrainingData, _ p: Period) -> [Insight] {
        let every = all(data, p)
        var pick: [Insight] = []
        for i in every where !pick.contains(where: { $0.sport == i.sport }) { pick.append(i) }
        for i in every where pick.count < 3 && !pick.contains(i) { pick.append(i) }
        return Array(pick.prefix(3)).sorted { $0.score > $1.score }
    }
}
