import SwiftUI

/// Training > Plans > Schedule plan (docs/design/plans/screens/SchedulePlan.dc.html). Bulk-adds
/// ScheduledSessions for an entire plan: pick training weekdays + a start date, and each week's
/// `PlanDay`s (which may legitimately differ week to week) are assigned round-robin onto the
/// selected weekdays in order, one week after another, until every week has been scheduled.
/// Only ever appends to `model.planLibrary.sessions` — never touches the log.
struct RDSchedulePlanScreen: View {
    @EnvironmentObject private var model: AppModel
    let planId: String
    @Binding var path: NavigationPath

    @State private var selectedWeekdays: Set<Int> = []
    @State private var startDate = Calendar.current.startOfDay(for: .now)
    @State private var skipBusyDays = true
    @State private var initialized = false

    private let calendar = Calendar.current
    private let weekdayLabels = ["M", "T", "W", "T", "F", "S", "S"]

    private var plan: TrainingPlan? { model.planLibrary.plan(withId: planId) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let plan {
                ScrollView {
                    VStack(alignment: .leading, spacing: RDSpacing.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plan.name).font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking()
                            Text("\(plan.days.count) sessions · \(plan.sessionsPerWeek) per week")
                                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                        startAndWeekdaysCard
                        previewCard(for: plan)
                        skipBusyToggleCard
                    }
                    .padding(.horizontal, RDSpacing.lg)
                    .padding(.vertical, RDSpacing.md)
                    .padding(.bottom, 130)
                }
                .safeAreaInset(edge: .bottom) { bottomBar(for: plan) }
            } else {
                Text("This plan is no longer available.").foregroundStyle(RDColor.muted).padding(RDSpacing.lg)
            }
        }
        .background(RDColor.background)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            guard !initialized, let plan else { return }
            if let fixed = Self.fixedWeekdays(plan) {
                selectedWeekdays = fixed
            } else {
                selectedWeekdays = Self.defaultWeekdays(count: plan.sessionsPerWeek)
            }
            if let suggested = plan.startDate.flatMap(Self.dayFormatter.date(from:)), suggested >= calendar.startOfDay(for: .now) {
                startDate = suggested
            }
            initialized = true
        }
    }

    private var header: some View {
        HStack {
            Button { path.removeLast() } label: {
                Text("Cancel").font(RDFont.sized(17)).foregroundStyle(RDColor.primaryText)
            }
            Spacer()
            Text("Schedule plan").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Spacer()
            Color.clear.frame(width: 56, height: 1)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
        .padding(.bottom, RDSpacing.xs)
    }

    private var startAndWeekdaysCard: some View {
        RDCard {
            HStack {
                Text("Start on").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                Spacer()
                DatePicker("", selection: $startDate, in: Date.now..., displayedComponents: .date)
                    .labelsHidden()
                    .tint(RDColor.primaryText)
            }
            RDRowDivider()
            HStack(alignment: .firstTextBaseline) {
                Text("Training days").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                Spacer()
                Text("\(selectedWeekdays.count) day\(selectedWeekdays.count == 1 ? "" : "s") a week")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { index in
                    Button {
                        var updated = selectedWeekdays
                        if updated.contains(index) { updated.remove(index) } else { updated.insert(index) }
                        if !updated.isEmpty { selectedWeekdays = updated }
                    } label: {
                        Text(weekdayLabels[index]).font(RDFont.bodyBold())
                            .foregroundStyle(selectedWeekdays.contains(index) ? RDColor.surface : RDColor.mutedAlt)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(selectedWeekdays.contains(index) ? RDColor.primary : RDColor.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func previewCard(for plan: TrainingPlan) -> some View {
        let sessions = generatedSessions(for: plan)
        return RDCard {
            HStack(alignment: .firstTextBaseline) {
                Text("Preview").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                Spacer()
                if let last = sessions.last {
                    Text("Ends " + last.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            if sessions.isEmpty {
                Text("Pick at least one training day to see a preview.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            } else {
                ForEach(Array(sessions.prefix(6))) { session in
                    let display = model.planLibrary.display(for: session)
                    HStack {
                        Text(session.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                            .font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt).frame(width: 96, alignment: .leading)
                        Text(display.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Spacer()
                        Text("Wk \(session.weekNumber)").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    .padding(.top, RDSpacing.xs)
                }
                if sessions.count > 6 {
                    Text("+ \(sessions.count - 6) more sessions").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
        }
    }

    private var skipBusyToggleCard: some View {
        RDCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Skip days that already have a session").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("Moves to your next training day instead").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
                Toggle("", isOn: $skipBusyDays).labelsHidden().tint(RDColor.primary)
            }
        }
    }

    private func bottomBar(for plan: TrainingPlan) -> some View {
        let sessions = generatedSessions(for: plan)
        return VStack(spacing: 4) {
            RDButton(title: "Add \(sessions.count) session\(sessions.count == 1 ? "" : "s") to calendar", style: .primary, size: .large) {
                guard !sessions.isEmpty else { return }
                model.schedulePlanSessions(sessions, planId: plan.id)
                path.removeLast()
            }
            .disabled(sessions.isEmpty)
            .opacity(sessions.isEmpty ? 0.5 : 1)
            Text("Only plans your calendar. Nothing is logged.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
        .padding(.bottom, RDSpacing.sm)
        .background(RDColor.hudPanel).background(.ultraThinMaterial)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// Weekdays an AI plan fixed for its days (mon…sun), or nil when any day has none.
    private static func fixedWeekdays(_ plan: TrainingPlan) -> Set<Int>? {
        let indexes = plan.days.compactMap(\.weekdayIndex)
        guard !plan.days.isEmpty, indexes.count == plan.days.count else { return nil }
        return Set(indexes)
    }

    /// Plans whose days carry a weekday: week N's day lands on that weekday of the Nth week from the
    /// start date's week. Days before the start date are skipped.
    private func weekdaySessions(for plan: TrainingPlan) -> [ScheduledSession] {
        let start = calendar.startOfDay(for: startDate)
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -offset, to: start) else { return [] }
        return plan.days.sorted { ($0.week, $0.index) < ($1.week, $1.index) }.compactMap { day in
            guard let weekday = day.weekdayIndex,
                  let date = calendar.date(byAdding: .day, value: (day.week - 1) * 7 + weekday, to: monday),
                  date >= start else { return nil }
            return ScheduledSession(id: UUID().uuidString, date: date, weekNumber: day.week, source: .plan(planId: plan.id, dayId: day.id))
        }
    }

    private func generatedSessions(for plan: TrainingPlan) -> [ScheduledSession] {
        if Self.fixedWeekdays(plan) != nil { return weekdaySessions(for: plan) }
        guard !selectedWeekdays.isEmpty else { return [] }
        var sessions: [ScheduledSession] = []
        var date = calendar.startOfDay(for: startDate)
        var week = 1
        var dayIndexInWeek = 0
        var guardCount = 0
        while week <= plan.weeksCount && guardCount < 2000 {
            guardCount += 1
            let weekDays = plan.days(inWeek: week).sorted { $0.index < $1.index }
            if weekDays.isEmpty {
                week += 1
                dayIndexInWeek = 0
                continue
            }
            let weekdayIndex = (calendar.component(.weekday, from: date) + 5) % 7
            if selectedWeekdays.contains(weekdayIndex) {
                let isBusy = skipBusyDays && !model.planLibrary.sessions(on: date, calendar: calendar).isEmpty
                if !isBusy {
                    let day = weekDays[dayIndexInWeek]
                    sessions.append(ScheduledSession(id: UUID().uuidString, date: date, weekNumber: week, source: .plan(planId: plan.id, dayId: day.id)))
                    dayIndexInWeek += 1
                    if dayIndexInWeek >= weekDays.count {
                        dayIndexInWeek = 0
                        week += 1
                    }
                }
            }
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(86400)
        }
        return sessions
    }

    private static func defaultWeekdays(count: Int) -> Set<Int> {
        guard count > 0 else { return [] }
        let n = min(count, 7)
        return Set((0..<n).map { Int((Double($0) * 7.0 / Double(n)).rounded()) % 7 })
    }
}

#Preview("Schedule plan") {
    let model = AppModel()
    let week1 = (1...3).map { PlanDay(id: "w1d\($0)", week: 1, index: $0, name: ["Push day", "Pull day", "Legs"][$0 - 1], kind: .strength, runTarget: nil, notes: nil, exercises: []) }
    let week2 = (1...3).map { PlanDay(id: "w2d\($0)", week: 2, index: $0, name: ["Push day", "Pull day", "Legs"][$0 - 1], kind: .strength, runTarget: nil, notes: nil, exercises: []) }
    let plan = TrainingPlan(
        id: "p1", name: "Push / Pull / Legs", type: .strength, weeksCount: 4, sessionsPerWeek: 3,
        progressionNote: nil, status: .draft, source: .app, sourceClient: nil, createdAt: .now, reviewedAt: nil,
        days: week1 + week2
    )
    model.planLibrary = TrainingPlanLibrary(plans: [plan])
    return NavigationStack { RDSchedulePlanScreen(planId: "p1", path: .constant(NavigationPath())) }
        .environmentObject(model)
}
