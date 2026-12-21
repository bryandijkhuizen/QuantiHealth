import SwiftUI

/// Training > Plans > New plan (docs/design/plans/screens/NewPlan.dc.html). Edits a local draft
/// only — nothing touches `model.planLibrary` until Cancel/"Save draft"/"Save & schedule" is
/// tapped, so backing out leaves no half-created plan behind. Design choice: NewPlan's days
/// "repeat every week" (as the mock itself says), so `templateDays` holds one representative
/// `PlanDay` per weekday slot; saving expands each into `weeksCount` real, independently-IDed
/// PlanDays with that same content. Per-week divergence is still fully supported by the data
/// model and by RDPlanDetailScreen — this wizard just doesn't expose editing it directly.
struct RDNewPlanScreen: View {
    @EnvironmentObject private var model: AppModel
    @Binding var path: NavigationPath

    @State private var name = ""
    @State private var type: TrainingPlanType = .strength
    @State private var weeksCount = 4
    @State private var sessionsPerWeek = 3
    @State private var progressionNote = ""
    @State private var templateDays: [PlanDay] = [
        PlanDay(id: UUID().uuidString, week: 1, index: 1, name: "Day 1", kind: .strength, runTarget: nil, notes: nil, exercises: []),
        PlanDay(id: UUID().uuidString, week: 1, index: 2, name: "Day 2", kind: .strength, runTarget: nil, notes: nil, exercises: []),
        PlanDay(id: UUID().uuidString, week: 1, index: 3, name: "Day 3", kind: .strength, runTarget: nil, notes: nil, exercises: [])
    ]
    @State private var editingIndex: Int?

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    Text("New plan").font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Name").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                        TextField("e.g. Push / Pull / Legs", text: $name)
                            .font(RDFont.body())
                            .padding(.horizontal, 14).frame(height: 50)
                            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                    }

                    settingsCard

                    HStack(alignment: .firstTextBaseline) {
                        Text("Days").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                        Spacer()
                        Text("Repeats every week").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    RDListCard {
                        ForEach(Array(templateDays.enumerated()), id: \.element.id) { index, day in
                            if index > 0 { RDRowDivider() }
                            Button { editingIndex = index } label: {
                                HStack(spacing: 12) {
                                    Text("\(index + 1)")
                                        .font(RDFont.sized(14, .heavy)).foregroundStyle(RDColor.primaryTintText)
                                        .frame(width: 32, height: 32)
                                        .background(RDColor.primaryTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(day.name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                        Text(day.exercises.isEmpty ? "Add exercises" : "\(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                                            .font(RDFont.caption()).foregroundStyle(day.exercises.isEmpty ? RDColor.primaryText : RDColor.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(RDFont.sized(13, .bold)).foregroundStyle(RDColor.muted)
                                }
                                .padding(.horizontal, RDSpacing.lg).frame(minHeight: 60)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Progression (optional)").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                        TextField("e.g. Add 1 rep per set each week", text: $progressionNote, axis: .vertical)
                            .font(RDFont.body())
                            .lineLimit(3...5)
                            .padding(RDSpacing.md)
                            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                    }
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
                .padding(.bottom, 130)
            }
        }
        .background(RDColor.background)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .onChange(of: sessionsPerWeek) { _ in resizeDays() }
        .onChange(of: type) { newType in
            for index in templateDays.indices { templateDays[index].kind = newType }
        }
        .sheet(item: Binding(get: { editingIndex.map { IndexBox($0) } }, set: { editingIndex = $0?.value })) { box in
            RDEditPlanDayScreen(day: $templateDays[box.value], dayNumber: box.value + 1, totalDays: templateDays.count)
        }
    }

    private struct IndexBox: Identifiable { let value: Int; var id: Int { value }; init(_ value: Int) { self.value = value } }

    private var header: some View {
        HStack {
            Button { path.removeLast() } label: {
                Text("Cancel").font(RDFont.sized(17)).foregroundStyle(RDColor.primaryText)
            }
            Spacer()
            Button {
                savePlan(scheduleAfter: false)
            } label: {
                Text("Save draft").font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryText)
            }
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
        .padding(.bottom, RDSpacing.xs)
    }

    private var settingsCard: some View {
        RDCard {
            VStack(alignment: .leading, spacing: RDSpacing.sm) {
                Text("Type").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                RDSegmentedControl(
                    options: [(value: TrainingPlanType.strength, title: "Strength"), (value: .running, title: "Running"), (value: .cycling, title: "Cycling"), (value: .hybrid, title: "Hybrid")],
                    selection: $type
                )
            }
            RDRowDivider()
            HStack {
                Text("Length").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                Spacer()
                HStack(spacing: 0) {
                    Button { weeksCount = max(1, weeksCount - 1) } label: {
                        Image(systemName: "minus").font(RDFont.sized(13, .bold)).frame(width: 36, height: 36)
                    }
                    Text("\(weeksCount) week\(weeksCount == 1 ? "" : "s")").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink).frame(minWidth: 70)
                    Button { weeksCount = min(16, weeksCount + 1) } label: {
                        Image(systemName: "plus").font(RDFont.sized(13, .bold)).frame(width: 36, height: 36)
                    }
                }
                .foregroundStyle(RDColor.primaryText)
                .background(RDColor.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            RDRowDivider()
            VStack(alignment: .leading, spacing: RDSpacing.sm) {
                Text("Sessions per week").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                HStack(spacing: 6) {
                    ForEach(2...6, id: \.self) { n in
                        Button { sessionsPerWeek = n } label: {
                            Text("\(n)").font(RDFont.bodyBold())
                                .foregroundStyle(sessionsPerWeek == n ? RDColor.surface : RDColor.mutedAlt)
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .background(sessionsPerWeek == n ? RDColor.primary : RDColor.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 4) {
            RDButton(title: "Save & schedule", style: .primary, size: .large) {
                savePlan(scheduleAfter: true)
            }
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            .opacity(name.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
            Text("You can also schedule it later from Plans.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
        .padding(.bottom, RDSpacing.sm)
        .background(RDColor.hudPanel).background(.ultraThinMaterial)
    }

    private func resizeDays() {
        if templateDays.count < sessionsPerWeek {
            for i in templateDays.count..<sessionsPerWeek {
                templateDays.append(PlanDay(id: UUID().uuidString, week: 1, index: i + 1, name: "Day \(i + 1)", kind: type, runTarget: nil, notes: nil, exercises: []))
            }
        } else if templateDays.count > sessionsPerWeek {
            templateDays.removeLast(templateDays.count - sessionsPerWeek)
        }
    }

    private func savePlan(scheduleAfter: Bool) {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { return }
        var expandedDays: [PlanDay] = []
        for week in 1...weeksCount {
            for template in templateDays {
                expandedDays.append(PlanDay(
                    id: UUID().uuidString, week: week, index: template.index, name: template.name, kind: template.kind,
                    runTarget: template.runTarget, notes: template.notes, exercises: template.exercises
                ))
            }
        }
        let plan = TrainingPlan(
            id: UUID().uuidString, name: trimmedName, type: type, weeksCount: weeksCount, sessionsPerWeek: sessionsPerWeek,
            progressionNote: progressionNote.trimmingCharacters(in: .whitespaces).isEmpty ? nil : progressionNote,
            status: .draft, source: .app, sourceClient: nil, createdAt: .now, reviewedAt: .now, days: expandedDays
        )
        model.savePlan(plan)
        if scheduleAfter {
            path.append(RDTrainingRoute.schedulePlan(planId: plan.id))
        } else {
            path.removeLast()
        }
    }
}

#Preview("New plan") {
    NavigationStack { RDNewPlanScreen(path: .constant(NavigationPath())) }
        .environmentObject(AppModel())
}
