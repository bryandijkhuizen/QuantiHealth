import SwiftUI

/// Training > Plans > Plan calendar (docs/design/plans/screens/PlanCalendar.dc.html). A month
/// grid of every ScheduledSession (plan / template / ad-hoc run), with a day list below and a
/// CTA that opens RDPlanSessionScreen to add a session on the selected day. Purely a calendar
/// over `model.planLibrary.sessions` — it never reads or writes the workout log.
struct RDPlanCalendarScreen: View {
    @EnvironmentObject private var model: AppModel
    @Binding var path: NavigationPath
    @State private var displayedMonth = RDPlanCalendarScreen.startOfMonth(.now)
    @State private var selectedDate = Calendar.current.startOfDay(for: .now)

    private let calendar = Calendar.current
    private let weekdaySymbols = ["M", "T", "W", "T", "F", "S", "S"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                header
                monthCard
                daySection
                RDButton(title: "Plan a session on this day", systemImage: "plus", style: .tint, size: .medium) {
                    path.append(RDTrainingRoute.planSession(date: selectedDate))
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 110)
        }
        .background(RDColor.background)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Button { path.removeLast() } label: {
                    HStack(spacing: 4) { Image(systemName: "chevron.left"); Text("Plans") }
                        .font(.system(size: 17)).foregroundStyle(RDColor.primary)
                }
                Spacer()
                Button {
                    displayedMonth = Self.startOfMonth(.now)
                    selectedDate = calendar.startOfDay(for: .now)
                } label: {
                    Text("Today").font(RDFont.captionBold()).foregroundStyle(RDColor.primary)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            HStack {
                Text(displayedMonth.formatted(.dateTime.month(.wide).year()))
                    .font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking()
                Spacer()
                HStack(spacing: 8) {
                    Button { shiftMonth(-1) } label: { monthArrow("chevron.left") }
                    Button { shiftMonth(1) } label: { monthArrow("chevron.right") }
                }
            }
            .padding(.top, RDSpacing.xs)
        }
    }

    private func monthArrow(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(RDColor.ink)
            .frame(width: 44, height: 44)
            .background(RDColor.surface, in: Circle())
    }

    private var monthCard: some View {
        RDCard {
            HStack {
                ForEach(weekdaySymbols.indices, id: \.self) { index in
                    Text(weekdaySymbols[index]).font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(gridDays.indices, id: \.self) { index in
                    if let date = gridDays[index] {
                        dayCell(date)
                    } else {
                        Color.clear.frame(height: 48)
                    }
                }
            }
            HStack(spacing: RDSpacing.lg) {
                legendDot(color: RDColor.primary, label: "Strength")
                legendDot(color: RDColor.run, label: "Run")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
        }
    }

    private func dayCell(_ date: Date) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
        let isToday = calendar.isDateInToday(date)
        let kinds = Set(model.planLibrary.sessions(on: date, calendar: calendar).map { model.planLibrary.display(for: $0).kind })
        return Button {
            selectedDate = calendar.startOfDay(for: date)
        } label: {
            VStack(spacing: 3) {
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(size: 15, weight: isToday || isSelected ? .heavy : .semibold))
                    .foregroundStyle(isSelected ? RDColor.surface : RDColor.ink)
                HStack(spacing: 3) {
                    if kinds.contains(.strength) || kinds.contains(.hybrid) {
                        Circle().fill(isSelected ? RDColor.surface : RDColor.primary).frame(width: 6, height: 6)
                    }
                    if kinds.contains(.running) {
                        Circle().fill(isSelected ? RDColor.surface : RDColor.run).frame(width: 6, height: 6)
                    }
                }
                .frame(height: 6)
            }
            .frame(height: 48)
            .frame(maxWidth: .infinity)
            .background(isSelected ? RDColor.primary : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var daySection: some View {
        let sessions = model.planLibrary.sessions(on: selectedDate, calendar: calendar).sorted { $0.id < $1.id }
        return VStack(alignment: .leading, spacing: RDSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(selectedDate.formatted(.dateTime.weekday(.wide).day().month(.wide)) + (calendar.isDateInToday(selectedDate) ? " · today" : ""))
                    .font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Spacer()
                if !sessions.isEmpty {
                    Text("\(sessions.count) planned").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            if sessions.isEmpty {
                RDCard {
                    VStack(spacing: 4) {
                        Text("Nothing planned").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text("Rest day, or add a session from one of your plans.")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                ForEach(sessions) { session in
                    let display = model.planLibrary.display(for: session)
                    Button {
                        path.append(RDTrainingRoute.plannedSession(sessionId: session.id))
                    } label: {
                        HStack(spacing: RDSpacing.md) {
                            Capsule().fill(display.kind == .running || display.kind == .cycling ? RDColor.run : RDColor.primary).frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(display.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                Text(display.subtitle).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(RDColor.muted)
                        }
                        .padding(RDSpacing.lg)
                        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var gridDays: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: displayedMonth) else { return [] }
        let weekday = calendar.component(.weekday, from: interval.start)
        let leadingBlanks = (weekday + 5) % 7
        var days: [Date?] = Array(repeating: nil, count: leadingBlanks)
        var current = interval.start
        while current < interval.end {
            days.append(current)
            current = calendar.date(byAdding: .day, value: 1, to: current)!
        }
        while days.count % 7 != 0 { days.append(nil) }
        return days
    }

    private func shiftMonth(_ delta: Int) {
        guard let next = calendar.date(byAdding: .month, value: delta, to: displayedMonth) else { return }
        displayedMonth = next
    }

    private static func startOfMonth(_ date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }
}

#Preview("Plan calendar") {
    let model = AppModel()
    let plan = TrainingPlan(
        id: "p1", name: "Push / Pull / Legs", type: .strength, weeksCount: 4, sessionsPerWeek: 3,
        progressionNote: nil, status: .scheduled, source: .app, sourceClient: nil, createdAt: .now, reviewedAt: nil,
        days: [PlanDay(id: "d1", week: 1, index: 1, name: "Push day", kind: .strength, runTarget: nil, notes: nil, exercises: [])]
    )
    let calendar = Calendar.current
    model.planLibrary = TrainingPlanLibrary(
        plans: [plan],
        sessions: [
            ScheduledSession(id: "s1", date: .now, weekNumber: 1, source: .plan(planId: "p1", dayId: "d1")),
            ScheduledSession(id: "s2", date: calendar.date(byAdding: .day, value: 2, to: .now) ?? .now, weekNumber: 1, source: .adHocRun(name: "Easy run · 8 km", target: RunTarget(distanceKm: 8, style: "Zone 2")))
        ]
    )
    return NavigationStack { RDPlanCalendarScreen(path: .constant(NavigationPath())) }
        .environmentObject(model)
}
