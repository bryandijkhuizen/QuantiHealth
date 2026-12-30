import SwiftUI

/// This week's goals and the streak, on the Workouts tab.
struct WeeklyGoalsEntrySection: View {
    @EnvironmentObject private var analysis: AnalysisModel
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            NavigationLink(value: AnalysisRoute.weeklyGoals) {
                if let progress = analysis.progress, let week = progress.currentWeek { summary(progress, week) }
                else if case .failed = analysis.progressState { PGNavRow(title: "Weekly goals", subtitle: "Could not be loaded", systemImage: "target") }
                else { PGNavRow(title: "Weekly goals", subtitle: "Loading…", systemImage: "target") }
            }
            // Back from a workout or another app, the week may have changed.
            .onAppear { Task { await analysis.loadProgress() } }
            .onChange(of: scenePhase) { phase in if phase == .active { Task { await analysis.loadProgress() } } }
        } header: { Text("Weekly goals").pgHeader() }
    }

    private func summary(_ progress: TrainingProgress, _ week: TrainingProgress.Week) -> some View {
        VStack(alignment: .leading, spacing: PGSpacing.md) {
            HStack {
                Text("Strength \(week.strengthSessions) of \(progress.goals.minStrengthSessions)").font(PGFont.headline()).foregroundStyle(PGColor.ink)
                Spacer(minLength: PGSpacing.sm)
                if progress.strengthStreak > 0 { PGTag("\(progress.strengthStreak)-week streak", accent: true) }
            }
            HStack(spacing: 0) {
                ForEach(Array(week.days.enumerated()), id: \.offset) { index, day in
                    VStack(spacing: PGSpacing.xs) {
                        Text(WeeklyGoalsView.letters[index % 7]).font(PGFont.text(12)).foregroundStyle(PGColor.muted)
                        GoalDot(status: plans.status(of: day))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, PGSpacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Weekly goals. Strength \(week.strengthSessions) of \(progress.goals.minStrengthSessions) this week, streak \(progress.strengthStreak) weeks")
    }
}

/// The weekly goals calendar: a dot per day and a mark for the strength goal. Read-only; the server decides what counts.
struct WeeklyGoalsView: View {
    static let letters = ["M", "T", "W", "T", "F", "S", "S"]
    private static let shownWeeks = 8

    @EnvironmentObject private var analysis: AnalysisModel
    @EnvironmentObject private var plans: PlansModel

    var body: some View {
        AnalysisPage(title: "Weekly goals") {
            if let progress = analysis.progress {
                if progress.weeks.isEmpty { AnalysisNotice(kind: .empty("No weeks to show yet.")) } else { content(progress) }
            } else if case let .failed(text) = analysis.progressState {
                AnalysisNotice(kind: .failed(text) { Task { await analysis.loadProgress() } })
            } else {
                AnalysisNotice(kind: .loading("Loading your weeks…"))
            }
        }
        .refreshable { await analysis.loadProgress() }
        .task { await analysis.loadProgress() }
    }

    @ViewBuilder private func content(_ progress: TrainingProgress) -> some View {
        PGCard {
            HStack(alignment: .top) {
                PGStat(label: "Strength streak", value: "\(progress.strengthStreak)", unit: progress.strengthStreak == 1 ? "week" : "weeks", size: 32)
                PGStat(label: "Weeks on target", value: "\(progress.completedWeeks.filter(\.strengthOk).count)", unit: "of \(progress.completedWeeks.count)", size: 32)
            }
        }
        PGCard {
            Text("Recent weeks").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            VStack(spacing: PGSpacing.xs) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 60, height: 1)
                    ForEach(Self.letters.indices, id: \.self) { Text(Self.letters[$0]).frame(maxWidth: .infinity) }
                    Image(systemName: "dumbbell.fill").frame(width: 32)
                }
                .font(PGFont.text(12)).foregroundStyle(PGColor.muted).accessibilityHidden(true)
                ForEach(progress.weeks.suffix(Self.shownWeeks)) { row($0) }
            }
            legend(progress.goals)
        }
    }

    private func row(_ week: TrainingProgress.Week) -> some View {
        HStack(spacing: 0) {
            Text(Self.weekLabel(week.start)).font(week.current ? PGFont.text(13, .semibold) : PGFont.text(13)).foregroundStyle(PGColor.ink)
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: 60, alignment: .leading)
            ForEach(Array(week.days.enumerated()), id: \.offset) { _, day in GoalDot(status: plans.status(of: day)).frame(maxWidth: .infinity) }
            mark(week.strengthOk, pending: week.current).frame(width: 32)
        }
        .frame(minHeight: 32)
        .padding(.horizontal, week.current ? PGSpacing.sm : 0)
        .background(week.current ? PGColor.surfaceRaised : .clear, in: RoundedRectangle(cornerRadius: PGRadius.chip, style: .continuous))
        .padding(.horizontal, week.current ? -PGSpacing.sm : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Week of \(Self.weekLabel(week.start)). \(week.days.filter { plans.status(of: $0) == .done }.count) training days. "
            + "Strength goal \(outcome(week.strengthOk, week.current)).")
    }

    private func outcome(_ ok: Bool, _ pending: Bool) -> String { ok ? "reached" : pending ? "not reached yet" : "missed" }

    @ViewBuilder private func mark(_ ok: Bool, pending: Bool) -> some View {
        if ok { Image(systemName: "checkmark.circle.fill").foregroundStyle(PGColor.success) }
        else if pending { Image(systemName: "circle.dashed").foregroundStyle(PGColor.muted) }
        else { Image(systemName: "xmark.circle.fill").foregroundStyle(PGColor.danger) }
    }

    private func legend(_ goals: TrainingProgress.Goals) -> some View {
        VStack(alignment: .leading, spacing: PGSpacing.sm) {
            HStack(spacing: PGSpacing.md) {
                ForEach([("Trained", TrainingProgress.Day.Status.done), ("Planned", .planned), ("Missed", .missed), ("Rest", .rest)], id: \.0) { name, status in
                    AnalysisLegend(text: name) { GoalDot(status: status) }
                }
            }
            AnalysisLegend(text: "Strength at least \(goals.minStrengthSessions) times") { Image(systemName: "dumbbell.fill").font(.system(size: 11)).foregroundStyle(PGColor.muted).frame(width: 16) }
        }
    }

    /// The Monday of the week, given as YYYY-MM-DD.
    static func weekLabel(_ day: String) -> String { date(day)?.formatted(.dateTime.day().month(.abbreviated)) ?? day }

    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

extension PlansModel {
    /// The server also counts runs and rides, done or planned. A day with only those is a rest day
    /// here, unless strength was planned as well.
    func status(of day: TrainingProgress.Day, now: Date = .now) -> TrainingProgress.Day.Status {
        let date = WeeklyGoalsView.date(day.date)
        var state = day.state
        if state == .done, day.strengthDone == false {
            guard day.planned != nil, let date else { return .rest }
            state = date < Calendar.current.startOfDay(for: now) ? .missed : .planned
        }
        guard state == .planned || state == .missed, let date, stored.current.hidesEverything(on: date, shown: library) else { return state }
        return .rest
    }
}

/// Filled when trained, grey when planned, a red ring when missed, a faint ring for rest.
struct GoalDot: View {
    let status: TrainingProgress.Day.Status

    var body: some View {
        Group {
            switch status {
            case .done: Circle().fill(PGColor.success)
            case .planned: Circle().fill(PGColor.muted.opacity(0.55))
            case .missed: Circle().strokeBorder(PGColor.danger, lineWidth: 2)
            case .rest: Circle().strokeBorder(PGColor.line, lineWidth: 1)
            }
        }
        .frame(width: 10, height: 10)
    }
}
