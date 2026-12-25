import SwiftUI

struct PlanPage: View {
    @Environment(AppState.self) private var state
    var sample: Dashboard
    @State private var openWeek: Day?
    @State private var width: CGFloat = 1156

    var body: some View {
        let data = sample.data, monday = DayMath.weekStart(data.today)
        let week = sample.plan.first { $0.monday == monday }
        let coming = sample.plan.filter { $0.monday > monday }.sorted { $0.monday < $1.monday }
        Page(title: "Plan", controls: false) {
            if sample.plan.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No plan yet").font(QVFont.head(20)).foregroundStyle(QV.ink)
                    Text("Sessions you schedule in Quantivita on your iPhone appear here.").font(QVFont.text()).foregroundStyle(QV.muted)
                }
                .card()
            } else {
                if let goal = sample.goal { goalCard(goal, data) }
                if let week {
                    let days = WeekPlan.days(week, data: data, liveSport: state.live?.sport)
                    thisWeek(days)
                    progress(days)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("This week").font(QVFont.head(20)).foregroundStyle(QV.ink)
                        Text("No plan for this week.").font(QVFont.text()).foregroundStyle(QV.muted)
                    }
                    .card()
                }
                if !coming.isEmpty { comingWeeks(coming, data) }
            }
        }
    }

    private func goalCard(_ goal: PlanGoal, _ data: TrainingData) -> some View {
        let left = goal.raceDay - data.today, number = PlanStats.weekNumber(goal, today: data.today)
        var before = 0
        let phases = goal.phases.map { phase -> (PlanGoal.Phase, Int) in defer { before += phase.weeks }; return (phase, before) }
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(goal.name).font(QVFont.head(20)).foregroundStyle(QV.ink).accessibilityAddTraits(.isHeader)
                    Text(Fmt.longDate(goal.raceDay)).font(QVFont.text()).foregroundStyle(QV.muted)
                    if let gap = PlanStats.gap(goal, data: data) {
                        Text(gap).font(QVFont.text()).foregroundStyle(QV.ink).padding(.top, 8).frame(maxWidth: 440, alignment: .leading)
                    }
                }
                Spacer(minLength: 20)
                if left >= 0 {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(String(left)).font(QVFont.head(44)).monospacedDigit().foregroundStyle(QV.ink)
                        Text(left == 1 ? "day to go" : "days to go").font(QVFont.text()).foregroundStyle(QV.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if !goal.phases.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(phases, id: \.0.name) { phase, offset in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 3) {
                                    ForEach(0..<phase.weeks, id: \.self) { i in
                                        RoundedRectangle(cornerRadius: 3).fill(offset + i + 1 == number ? QV.mint : QV.control).frame(height: 10)
                                    }
                                }
                                HStack(spacing: 6) {
                                    Text(phase.name).font(QVFont.text(14, .medium)).foregroundStyle(QV.ink)
                                    Text(Fmt.plural(phase.weeks, "week")).font(QVFont.text(13)).foregroundStyle(QV.muted)
                                }
                                .lineLimit(1)
                            }
                            // As wide as its share of the weeks.
                            .frame(width: max(40, (width - 2 * QV.cardPadding - 10 * CGFloat(goal.phases.count - 1)) * CGFloat(phase.weeks) / CGFloat(max(goal.totalWeeks, 1))), alignment: .leading)
                        }
                    }
                    if let number {
                        Text("Week \(number) of \(goal.totalWeeks). The filled block is this week.").font(QVFont.text()).foregroundStyle(QV.muted)
                    }
                }
            }
        }
        .card()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .id("goal")
    }

    private func thisWeek(_ days: [WeekPlan.DayEntry]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "This week") { Text(WeekPlan.summary(days)).font(QVFont.text()).foregroundStyle(QV.muted).lineLimit(1) }
            HStack(alignment: .top, spacing: 8) {
                ForEach(days) { day in WeekDayCell(day: day, showsTime: true) }
            }
            .fixedSize(horizontal: false, vertical: true)
            if days.contains(where: { $0.status == .missed }) {
                Text("Missed sessions are not moved. The other sessions stay as planned.").font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, 14)
            }
        }
        .card()
        .id("week")
    }

    private func progress(_ days: [WeekPlan.DayEntry]) -> some View {
        let rows = PlanStats.progress(days)
        let top = max(rows.map { max($0.plannedSeconds, $0.doneSeconds) }.max() ?? 1, 1)
        let planned = rows.reduce(0) { $0 + $1.plannedSeconds }, done = rows.reduce(0) { $0 + $1.doneSeconds }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Planned and done per sport") {
                Text(planned > 0 ? "\(Fmt.hm(done)) of \(Fmt.hm(planned)) this week" : "\(Fmt.hm(done)) done this week").font(QVFont.text()).foregroundStyle(QV.muted)
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                ForEach(rows) { row in
                    GridRow {
                        HStack(spacing: 8) {
                            SportIcon(sport: row.sport, size: 15)
                            Text(row.sport.title).font(QVFont.text(14, .medium)).foregroundStyle(QV.ink)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 5).strokeBorder(QV.axis, lineWidth: 1)
                                    .frame(width: max(row.plannedSeconds > 0 ? 6 : 0, geo.size.width * row.plannedSeconds / top))
                                RoundedRectangle(cornerRadius: 5).fill(row.sport.color)
                                    .frame(width: row.doneSeconds > 0 ? max(6, geo.size.width * row.doneSeconds / top) : 0)
                            }
                        }
                        .frame(height: 14).frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                        Text("\(row.doneSeconds > 0 ? Fmt.hm(row.doneSeconds) : "0 min")\(row.plannedSeconds > 0 ? " of \(Fmt.hm(row.plannedSeconds))" : "")")
                            .font(QVFont.text()).monospacedDigit().foregroundStyle(QV.ink).gridColumnAlignment(.trailing)
                        Text("\(row.doneSessions) of \(Fmt.plural(row.sessions, "session"))").font(QVFont.text()).foregroundStyle(QV.muted).gridColumnAlignment(.trailing)
                    }
                }
            }
            Text("Outline: planned. Filled: done.").font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, 14)
        }
        .card()
        .id("prog")
    }

    private func comingWeeks(_ weeks: [PlanWeek], _ data: TrainingData) -> some View {
        let top = max(weeks.map(PlanStats.seconds).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Coming weeks") { LegendText(text: "Open a week to see its sessions") }
            ForEach(weeks, id: \.monday) { week in
                let seconds = PlanStats.seconds(week), open = openWeek == week.monday
                Rectangle().fill(QV.line).frame(height: 1)
                Button { openWeek = open ? nil : week.monday } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(QV.muted)
                            .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                        Text("\(Fmt.dayMonth(week.monday)) to \(Fmt.dayMonth(week.monday + 6))").font(QVFont.text(14, .medium)).foregroundStyle(QV.ink)
                            .frame(width: 150, alignment: .leading)
                        Text(week.phase + (data.fmt.date(week.monday + 6) == data.fmt.date(sample.goal?.raceDay ?? -1) ? ", race week" : ""))
                            .font(QVFont.text()).foregroundStyle(QV.muted).frame(width: 130, alignment: .leading)
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 3).fill(QV.control).frame(width: geo.size.width * seconds / top)
                        }
                        .frame(height: 6).frame(maxWidth: .infinity).accessibilityHidden(true)
                        Text(seconds > 0 ? Fmt.hm(seconds) : Fmt.plural(week.days.compactMap { $0 }.count, "session"))
                            .font(QVFont.text()).monospacedDigit().foregroundStyle(QV.ink).frame(width: 90, alignment: .trailing)
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(open ? "Hides the sessions" : "Shows the sessions")
                if open {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(week.days.enumerated()), id: \.offset) { i, session in
                            HStack(spacing: 10) {
                                Text(Fmt.weekday(week.monday + i)).font(QVFont.text()).foregroundStyle(QV.muted).frame(width: 44, alignment: .leading)
                                if let session {
                                    SportIcon(sport: session.sport, size: 14)
                                    Text(session.title + (session.km.map { " \(Fmt.plain($0)) km" } ?? "")).font(QVFont.text()).foregroundStyle(QV.ink)
                                    if session.seconds > 0 { Text(Fmt.hm(session.seconds)).font(QVFont.text()).foregroundStyle(QV.muted) }
                                } else {
                                    Text("Rest").font(QVFont.text()).foregroundStyle(QV.muted)
                                }
                            }
                        }
                    }
                    .padding(.leading, 25).padding(.bottom, 14)
                }
            }
        }
        .card()
        .id("next")
    }
}

/// One day of this week's plan.
struct WeekDayCell: View {
    var day: WeekPlan.DayEntry
    /// Also the planned time, and the recorded time once it is done.
    var showsTime = false

    var body: some View {
        let isToday = day.status == .today || day.status == .live
        VStack(alignment: .leading, spacing: 6) {
            Text("\(Fmt.weekday(day.day)) \(DayMath.ymd(day.day).day)").labelStyle()
            HStack(alignment: .top, spacing: 5) {
                SportIcon(sport: day.session.sport, size: 14)
                Text(day.what).font(QVFont.text(13, .medium)).foregroundStyle(QV.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            if showsTime, let seconds = day.workout?.seconds ?? (day.session.seconds > 0 ? day.session.seconds : nil) {
                Text(Fmt.hm(seconds) + (day.workout == nil ? " planned" : " done")).font(QVFont.text(12)).foregroundStyle(QV.muted)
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
}
