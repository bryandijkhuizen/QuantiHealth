import SwiftUI

/// Training > Plans > Plan a session (docs/design/plans/screens/PlanSession.dc.html). Adds a
/// single ScheduledSession to `date` from one of three sources: a plan's day (week 1's version
/// of that day — the per-week specifics are handled by RDSchedulePlanScreen's bulk flow, not
/// here), a saved template, or a fixed ad-hoc run preset. Only ever appends to
/// `model.planLibrary.sessions` — never touches the log.
struct RDPlanSessionScreen: View {
    @EnvironmentObject private var model: AppModel
    let date: Date
    @Binding var path: NavigationPath
    @State private var tab = "plan"
    @State private var selectedId: String?

    private static let runPresets: [(name: String, meta: String, target: RunTarget)] = [
        ("Easy run · 8 km", "Zone 2", RunTarget(distanceKm: 8, style: "Zone 2")),
        ("Tempo run · 6 km", "Comfortably hard", RunTarget(distanceKm: 6, style: "Comfortably hard")),
        ("Long run · 14 km", "Slow and steady", RunTarget(distanceKm: 14, style: "Slow and steady")),
        ("Intervals", "6 × 800 m", RunTarget(distanceKm: nil, style: "6 × 800 m"))
    ]

    private var planOptions: [(id: String, name: String, meta: String)] {
        model.planLibrary.plans.flatMap { plan in
            plan.days(inWeek: 1).sorted { $0.index < $1.index }.map { day in
                let suffix = day.kind == .running || day.kind == .cycling ? "" : " · \(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")"
                return (id: "\(plan.id)|\(day.id)", name: day.name, meta: "\(plan.name)\(plan.status == .draft ? " (draft)" : "")\(suffix)")
            }
        }
    }

    private var templateOptions: [(id: String, name: String, meta: String)] {
        model.planLibrary.templates.map { ($0.id, $0.name, "Template · \($0.exercises.count) exercise\($0.exercises.count == 1 ? "" : "s")") }
    }

    private var runOptions: [(id: String, name: String, meta: String)] {
        Self.runPresets.enumerated().map { (String($0.offset), $0.element.name, $0.element.meta) }
    }

    private var currentOptions: [(id: String, name: String, meta: String)] {
        switch tab {
        case "plan": return planOptions
        case "template": return templateOptions
        default: return runOptions
        }
    }

    private var hint: String {
        switch tab {
        case "plan": return "Pick a day from one of your plans."
        case "template": return "Your saved templates."
        default: return "A run without exercises. Distance is a target."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    RDSegmentedControl(
                        options: [(value: "plan", title: "From a plan"), (value: "template", title: "Template"), (value: "run", title: "Run")],
                        selection: $tab
                    )
                    Text(hint).font(RDFont.caption()).foregroundStyle(RDColor.muted)

                    if currentOptions.isEmpty {
                        RDCard {
                            Text(tab == "template" ? "No saved templates yet." : "Nothing here yet.")
                                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                    } else {
                        RDListCard {
                            ForEach(Array(currentOptions.enumerated()), id: \.element.id) { index, option in
                                Button { selectedId = option.id } label: {
                                    HStack(spacing: 12) {
                                        Circle()
                                            .strokeBorder(selectedId == option.id ? RDColor.primary : RDColor.inactiveBorder, lineWidth: selectedId == option.id ? 7 : 2)
                                            .frame(width: 22, height: 22)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(option.name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                            Text(option.meta).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                                        }
                                        Spacer()
                                    }
                                    .frame(minHeight: 62)
                                }
                                .buttonStyle(.plain)
                                if index < currentOptions.count - 1 { RDRowDivider() }
                            }
                        }
                    }
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
                .padding(.bottom, 130)
            }
        }
        .background(RDColor.background)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: tab) { _ in selectedId = nil }
        .safeAreaInset(edge: .bottom) { bottomBar }
    }

    private var header: some View {
        HStack {
            Button { path.removeLast() } label: {
                Text("Cancel").font(RDFont.sized(17)).foregroundStyle(RDColor.primaryText)
            }
            Spacer()
            Text("Plan a session").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Spacer()
            Color.clear.frame(width: 56, height: 1)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
        .padding(.bottom, RDSpacing.xs)
    }

    private var bottomBar: some View {
        VStack(spacing: 4) {
            RDButton(title: "Add to \(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))", style: .primary, size: .large, fillWidth: true) {
                guard let session = buildSession() else { return }
                model.addScheduledSessions([session])
                path.removeLast()
            }
            .disabled(selectedId == nil)
            .opacity(selectedId == nil ? 0.5 : 1)
            Text("Only plans your calendar. Nothing is logged.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
        .padding(.bottom, RDSpacing.sm)
        .background(RDColor.hudPanel).background(.ultraThinMaterial)
    }

    private func buildSession() -> ScheduledSession? {
        guard let selectedId else { return nil }
        switch tab {
        case "plan":
            let parts = selectedId.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return ScheduledSession(id: UUID().uuidString, date: date, weekNumber: 1, source: .plan(planId: parts[0], dayId: parts[1]))
        case "template":
            return ScheduledSession(id: UUID().uuidString, date: date, weekNumber: 1, source: .template(templateId: selectedId))
        default:
            guard let index = Int(selectedId), Self.runPresets.indices.contains(index) else { return nil }
            let preset = Self.runPresets[index]
            return ScheduledSession(id: UUID().uuidString, date: date, weekNumber: 1, source: .adHocRun(name: preset.name, target: preset.target))
        }
    }
}

#Preview("Plan a session") {
    let model = AppModel()
    let plan = TrainingPlan(
        id: "p1", name: "Push / Pull / Legs", type: .strength, weeksCount: 4, sessionsPerWeek: 3,
        progressionNote: nil, status: .scheduled, source: .app, sourceClient: nil, createdAt: .now, reviewedAt: nil,
        days: [
            PlanDay(id: "d1", week: 1, index: 1, name: "Push day", kind: .strength, runTarget: nil, notes: nil, exercises: [PlannedExercise(id: "e1", order: 0, exerciseName: "Bench Press", targetSets: 4, repRangeLow: 6, repRangeHigh: 8, targetRIR: 2, notes: nil)]),
            PlanDay(id: "d2", week: 1, index: 2, name: "Pull day", kind: .strength, runTarget: nil, notes: nil, exercises: [])
        ]
    )
    model.planLibrary = TrainingPlanLibrary(plans: [plan])
    return NavigationStack { RDPlanSessionScreen(date: .now, path: .constant(NavigationPath())) }
        .environmentObject(model)
}
