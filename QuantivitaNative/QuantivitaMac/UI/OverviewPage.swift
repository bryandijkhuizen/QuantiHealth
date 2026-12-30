import SwiftUI

struct OverviewPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.pageWidth) private var width
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data)
        Page(title: "Overview") {
            PageNote(text: Fmt.longDate(data.today))
            if let live = state.live { LiveCard(live: live, isSample: sample.isSample).id("live") }
            nowRow(data)
            if data.log.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No workouts yet").font(QVFont.head(20)).foregroundStyle(QV.ink)
                    Text("Workouts appear here by themselves once Quantivita on your iPhone has sent them.").font(QVFont.text()).foregroundStyle(QV.muted)
                }
                .card()
            } else {
                InsightsCard(insights: Insights.forOverview(data, p), showSport: true)
                sportCards(data, p)
                hours(data, p)
            }
            if !sample.health.isEmpty { health }
            if !data.log.isEmpty { lastFive(data) }
        }
    }

    // MARK: Today and this week

    @ViewBuilder private func nowRow(_ data: TrainingData) -> some View {
        let today = todayCard, week = weekCard(data)
        if width >= 1000 {
            HStack(alignment: .top, spacing: QV.gap) {
                today.frame(width: 270).frame(maxHeight: .infinity)
                week.frame(maxHeight: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            today
            week
        }
    }

    private var todayCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: sample.staleSince == nil ? "Today" : "Last values")
            // Next to the week the values stand under each other; in a narrow window, next to each other.
            let rows = Group {
                todayRow("Steps", sample.today.steps.map { Fmt.num($0) }, "")
                todayRow("Energy", sample.today.energyKcal.map { Fmt.num($0) }, "kcal")
                if sample.today.heartRate == nil, let resting = sample.today.restingHeartRate {
                    todayRow("Resting HR", String(resting), "bpm")
                } else {
                    todayRow("Heart rate", sample.today.heartRate.map { String($0) }, "bpm")
                }
            }
            if width >= 1000 { VStack(spacing: 10) { rows } } else { HStack(spacing: 40) { rows } }
            Spacer(minLength: 0)
        }
        .card()
    }

    /// A value that was not measured says so; it is never shown as 0.
    private func todayRow(_ label: String, _ value: String?, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).labelStyle()
            if width >= 1000 { Spacer() }
            if let value {
                BigValue(value: value, unit: unit, size: 22)
            } else {
                Text("No data").font(QVFont.text()).foregroundStyle(QV.muted)
            }
        }
        .frame(minHeight: 28)
    }

    @ViewBuilder private func weekCard(_ data: TrainingData) -> some View {
        let monday = DayMath.weekStart(data.today)
        if let week = sample.plan.first(where: { $0.monday == monday }) {
            let days = WeekPlan.days(week, data: data, liveSport: state.live?.sport)
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(title: "This week") {
                    HStack(spacing: 14) {
                        Text(WeekPlan.summary(days)).font(QVFont.text()).foregroundStyle(QV.muted).lineLimit(1)
                        LinkButton(title: "Open plan") { state.go(.plan) }
                    }
                }
                HStack(alignment: .top, spacing: 8) {
                    ForEach(days) { day in dayCell(day) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .card()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("This week").font(QVFont.head(20)).foregroundStyle(QV.ink)
                Text("No plan for this week.").font(QVFont.text()).foregroundStyle(QV.muted)
            }
            .card()
        }
    }

    private func dayCell(_ day: WeekPlan.DayEntry) -> some View {
        let isToday = day.status == .today || day.status == .live
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(Fmt.weekday(day.day)) \(DayMath.ymd(day.day).day)").labelStyle()
            HStack(alignment: .top, spacing: 5) {
                SportIcon(sport: day.session.sport, size: 14)
                Text(day.what).font(QVFont.text(13, .medium)).foregroundStyle(QV.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            StatusChip(status: day.status)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(QV.raised.opacity(day.status == .planned ? 0.55 : 1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isToday ? QV.mint : .clear, lineWidth: 1.5))
        .accessibilityElement(children: .combine)
    }

    // MARK: Sports

    private func sportCards(_ data: TrainingData, _ p: Period) -> some View {
        let sports = data.sports
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: QV.gap), count: width >= 1000 ? min(4, max(1, sports.count)) : 2), spacing: QV.gap) {
            ForEach(sports) { sport in SportCard(sport: sport, data: data, period: p) }
        }
    }

    // MARK: Hours

    private func hours(_ data: TrainingData, _ p: Period) -> some View {
        let order: [Sport] = [.strength, .running, .cycling, .skating, .swimming].filter { data.sports.contains($0) }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Training hours per week") {
                HStack(spacing: 16) {
                    ForEach(order) { sport in
                        HStack(spacing: 6) { LegendSwatch(color: sport.color, pattern: sport.pattern); LegendText(text: sport.title) }
                    }
                    LegendText(text: "Dashed: week not complete")
                }
            }
            BarsChart(buckets: data.buckets(data.current(nil, p), p, unit: .week),
                      series: order.map { sport in
                          BarSeries(name: sport.title, color: sport.color, pattern: sport.pattern) { b in
                              Stats.seconds(b.workouts.filter { $0.sport == sport }) / 3600
                          }
                      },
                      height: 230, leftInset: 34, unit: .week,
                      title: { Fmt.hm($0 * 3600) }, detail: { Fmt.hm($0 * 3600) }, topLabel: { Fmt.hm($0 * 3600) }, word: "session")
        }
        .card()
        .id("hours")
    }

    // MARK: Recovery

    private var health: some View {
        VStack(alignment: .leading, spacing: 14) {
            DividedColumns(items: sample.health) { reading in
                VStack(alignment: .leading, spacing: 6) {
                    Text(reading.label).labelStyle()
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        BigValue(value: reading.value, unit: reading.unit)
                        if reading.estimate { EstimateTag() }
                    }
                    RangeBar(reading: reading)
                    HStack(spacing: 4) {
                        Text((reading.outside ?? (reading.normal == nil ? "Normal range" : "Normal")) + ":").foregroundStyle(reading.outside == nil ? QV.muted : QV.warn)
                        Text(reading.normalText).foregroundStyle(QV.muted)
                    }
                    .font(QVFont.text(13)).lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            Text("Latest measurement. Your normal range comes from the last 60 days.").font(QVFont.text()).foregroundStyle(QV.muted)
        }
        .card()
    }

    // MARK: Last workouts

    private func lastFive(_ data: TrainingData) -> some View {
        let columns: [WorkoutColumn] = [
            WorkoutColumn(id: "title", title: "Workout", wide: true, showsIcon: true, sort: { .text($0.title) }, text: { $0.title }),
            .date(data.fmt),
            WorkoutColumn(id: "size", title: "Distance or volume", trailing: true, sort: { _ in nil },
                          text: { w in w.volumeKg.map { Fmt.num($0) + " kg" } ?? w.distanceKm.map { Fmt.num($0, 2) + " km" } }),
            .time,
            WorkoutColumn(id: "rate", title: "Pace, speed or sets", trailing: true, sort: { _ in nil }, text: { w in
                if w.sport == .running { return w.paceSecondsPerKm.map { Fmt.mmss($0) + " /km" } }
                if let v = w.speedKmh { return Fmt.num(v, 1) + " km/h" }
                return w.sets.map { Fmt.plural($0, "set") }
            }),
            .heartRate,
        ]
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Last five workouts") { LinkButton(title: "All workouts") { state.go(.workouts) } }
            WorkoutTable(columns: columns, workouts: Array(data.log.prefix(5)), sortable: false)
        }
        .card()
    }
}

/// Status of a planned day: an icon and a word, never colour alone.
struct StatusChip: View {
    var status: WeekPlan.Status

    var body: some View {
        let (symbol, color): (String, Color) = switch status {
        case .done: ("checkmark", QV.ok)
        case .missed: ("exclamationmark.triangle", QV.warn)
        case .live, .today: ("circle", QV.mint)
        case .planned: ("circle", QV.muted)
        case .noData: ("minus", QV.muted)
        }
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
            Text(status.label).font(QVFont.text(12, .medium)).lineLimit(1)
        }
        .foregroundStyle(color)
    }
}

/// One sport on Overview: its total, the difference, and volume per week or month. Opens the sport page.
private struct SportCard: View {
    @Environment(AppState.self) private var state
    var sport: Sport
    var data: TrainingData
    var period: Period
    @State private var hover = false

    var body: some View {
        let ws = data.current(sport, period), strength = sport == .strength
        let amount: (DashWorkout) -> Double? = strength ? { $0.volumeKg } : { $0.distanceKm }
        let total = Stats.sum(ws, amount)
        let buckets = data.buckets(ws, period, unit: period.unit)
        Button { state.go(.sport(sport)) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    SportIcon(sport: sport, size: 17)
                    Text(sport.title).font(QVFont.head(20)).foregroundStyle(QV.ink)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(hover ? QV.mint : QV.muted)
                }
                .padding(.bottom, 8)
                BigValue(value: strength ? Fmt.num(total) : Fmt.km(total), unit: strength ? "kg" : "km", size: 32)
                DeltaLabel(delta: data.delta({ Stats.sum($0, amount) }, sport: sport, period: period, compare: state.compareOn),
                           suffix: " than \(period.previousLabel ?? "")")
                HStack {
                    Text(Fmt.plural(ws.count, "session"))
                    Spacer()
                    Text(Fmt.hm(Stats.seconds(ws)))
                }
                .font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, 6).padding(.bottom, 10)
                SparkBars(values: buckets.map { Stats.sum($0.workouts, amount) }, partial: buckets.map(\.partial), color: sport.color)
            }
            .card()
            .overlay(RoundedRectangle(cornerRadius: QV.cardRadius).strokeBorder(hover ? QV.control : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(sport.title)")
    }
}

/// Where the latest value sits against the normal range.
private struct RangeBar: View {
    var reading: Dashboard.HealthReading

    var body: some View {
        GeometryReader { geo in
            let span = reading.scale.upperBound - reading.scale.lowerBound
            let x = { (v: Double) in CGFloat((v - reading.scale.lowerBound) / span) * geo.size.width }
            ZStack(alignment: .leading) {
                Capsule().fill(QV.raised).frame(height: 6)
                if let normal = reading.normal {
                    Capsule().fill(QV.control).frame(width: x(normal.upperBound) - x(normal.lowerBound), height: 6)
                        .offset(x: x(normal.lowerBound))
                }
                Circle().fill(reading.isHeartRate ? QV.heart : QV.info).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(QV.card, lineWidth: 2))
                    .offset(x: min(max(0, x(reading.position) - 6), geo.size.width - 12))
            }
            .frame(height: 12)
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}
