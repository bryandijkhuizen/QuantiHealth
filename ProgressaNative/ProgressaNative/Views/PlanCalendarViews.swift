import SwiftUI

// MARK: Calendar

struct PlanCalendarView: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.pgAccent) private var accent
    @State private var month = PlanCalendarView.startOfMonth(.now)
    @State private var selected = Calendar.current.startOfDay(for: .now)
    @State private var adding = false
    private let calendar = Calendar.current

    var body: some View {
        let byDay = Dictionary(grouping: plans.library.sessions) { calendar.startOfDay(for: $0.date) }
        PGList {
            Section {
                VStack(spacing: PGSpacing.md) {
                    HStack {
                        Text(month.formatted(.dateTime.month(.wide).year())).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                        Spacer()
                        Button { shift(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.pgRound).accessibilityLabel("Previous month")
                        Button { shift(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.pgRound).accessibilityLabel("Next month")
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                        ForEach(0..<7, id: \.self) { index in
                            Text(Calendar.planWeekdays[index].prefix(1)).font(PGFont.micro()).foregroundStyle(PGColor.muted).accessibilityHidden(true)
                        }
                        ForEach(Array(grid.enumerated()), id: \.offset) { _, date in
                            if let date { cell(date, sessions: byDay[date] ?? []) } else { Color.clear.frame(height: 46) }
                        }
                    }
                }
                .padding(.vertical, PGSpacing.sm)
            }
            Section {
                let sessions = (byDay[selected] ?? []).sorted { $0.id < $1.id }
                if sessions.isEmpty { Text("Nothing planned").foregroundStyle(PGColor.muted) }
                ForEach(sessions) { session in
                    NavigationLink(value: PlanRoute.session(session.id)) { PlannedSessionRow(session: session) }
                }
                .onDelete { offsets in for index in offsets { plans.remove(sessionId: sessions[index].id) } }
                Button { adding = true } label: { Label("Add a session", systemImage: "plus") }
            } header: { Text(planDateText(selected)).pgHeader() }
        }
        .navigationTitle("Calendar").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Today") { month = Self.startOfMonth(.now); selected = calendar.startOfDay(for: .now) } }
        .refreshable { await plans.sync() }
        .sheet(isPresented: $adding) { AddPlannedSessionView(date: selected) }
    }

    private func cell(_ date: Date, sessions: [ScheduledSession]) -> some View {
        let isSelected = date == selected
        return Button { selected = date } label: {
            VStack(spacing: 4) {
                Text("\(calendar.component(.day, from: date))")
                    .font(PGFont.text(15, calendar.isDateInToday(date) ? .bold : .regular))
                    .foregroundStyle(isSelected ? PGColor.onAccent : calendar.isDateInToday(date) ? accent.text : PGColor.ink)
                Circle().fill(isSelected ? PGColor.onAccent : accent.color).frame(width: 6, height: 6).opacity(sessions.isEmpty ? 0 : 1)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(isSelected ? accent.color : .clear, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(date.formatted(date: .complete, time: .omitted)), \(sessions.count) planned")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var grid: [Date?] {
        guard let days = calendar.range(of: .day, in: .month, for: month) else { return [] }
        return Array(repeating: nil, count: PlanScheduler.weekdayIndex(month, calendar: calendar))
            + days.map { calendar.date(byAdding: .day, value: $0 - 1, to: month).map(calendar.startOfDay) }
    }

    private func shift(_ months: Int) {
        guard let next = calendar.date(byAdding: .month, value: months, to: month) else { return }
        month = next
        selected = calendar.isDate(next, equalTo: .now, toGranularity: .month) ? calendar.startOfDay(for: .now) : next
    }

    private static func startOfMonth(_ date: Date) -> Date { Calendar.current.dateInterval(of: .month, for: date)?.start ?? date }
}

/// One session on a date: a day of a plan, a saved template or a run.
private struct AddPlannedSessionView: View {
    private enum Source: String, CaseIterable, Identifiable { case plan = "Plan", template = "Template", run = "Run"; var id: String { rawValue } }

    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    let date: Date
    @State private var source: Source = .plan
    @State private var runName = "Easy run"
    @State private var distance = "5"
    @State private var style = "Zone 2"

    var body: some View {
        NavigationStack {
            PGForm {
                Section { Picker("From", selection: $source) { ForEach(Source.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) }.pgPlainRow()
                switch source {
                case .plan: planDays
                case .template: templates
                case .run: run
                }
            }
            .navigationTitle(planDateText(date)).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .environment(\.pgTabBarInset, 0)
    }

    @ViewBuilder private var planDays: some View {
        let active = plans.library.plans.filter { $0.status != .archived && !$0.needsReview && !$0.days.isEmpty }
        if active.isEmpty { Text("No plans to pick from yet.").foregroundStyle(PGColor.muted) }
        ForEach(active) { plan in
            Section {
                ForEach(1...max(plan.weeksCount, 1), id: \.self) { week in
                    if plan.weeksCount == 1 { rows(plan, week) } else { DisclosureGroup("Week \(week)") { rows(plan, week) } }
                }
            } header: { Text(plan.name).pgHeader() }
        }
    }

    private func rows(_ plan: TrainingPlan, _ week: Int) -> some View {
        ForEach(plan.days(inWeek: week)) { day in
            row(day.name, day.summary) { add(.plan(planId: plan.id, dayId: day.id), week: week) }
        }
    }

    @ViewBuilder private var templates: some View {
        Section {
            if plans.library.templates.isEmpty { Text("Save a planned session as a template to use it again here.").foregroundStyle(PGColor.muted) }
            ForEach(plans.library.templates) { template in
                row(template.name, template.kind.isEndurance ? template.runTarget?.shortSummary ?? "" : "\(template.exercises.count) exercise\(template.exercises.count == 1 ? "" : "s")") {
                    add(.template(templateId: template.id), week: 1)
                }
            }
            .onDelete { offsets in for id in offsets.map({ plans.library.templates[$0].id }) { plans.deleteTemplate(id: id) } }
        }
    }

    private var run: some View {
        Section {
            TextField("Name", text: $runName)
            LabeledContent("Distance (km)") { TextField("None", text: $distance).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            LabeledContent("Style") { TextField("Zone 2", text: $style).multilineTextAlignment(.trailing) }
            Button("Add run") {
                add(.adHocRun(name: runName.trimmingCharacters(in: .whitespacesAndNewlines),
                              target: RunTarget(distanceKm: Double(distance.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil }, style: style)), week: 1)
            }
            .disabled(runName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func row(_ title: String, _ subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                Text(subtitle).font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
    }

    private func add(_ source: ScheduledSessionSource, week: Int) {
        plans.add(ScheduledSession(id: UUID().uuidString, date: Calendar.current.startOfDay(for: date), weekNumber: week, source: source))
        dismiss()
    }
}

// MARK: One planned session

struct PlannedSessionView: View {
    @EnvironmentObject private var model: ProgressaModel
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    /// Moving a session without a plan gives it a new id.
    @State private var sessionId: String
    @State private var lastTime: [String: String] = [:]
    @State private var starting = false
    @State private var choosing: ExerciseChoice?
    @State private var workoutId: String?
    @State private var recording = false
    @State private var importAround: Date?
    @State private var moving = false
    @State private var confirmingRemove = false
    @State private var savedTemplate = false
    @State private var watchStatus: String?

    init(sessionId: String) { _sessionId = State(initialValue: sessionId) }

    private var session: ScheduledSession? { plans.library.sessions.first { $0.id == sessionId } }

    var body: some View {
        PGList {
            if let session { content(session, plans.library.training(for: session)) }
            else { Text("This session is no longer planned.").foregroundStyle(PGColor.muted) }
        }
        .navigationTitle("Planned session").navigationBarTitleDisplayMode(.inline)
        .toolbar { if let session { menu(plans.library.training(for: session)) } }
        .navigationDestination(isPresented: Binding(get: { workoutId != nil }, set: { if !$0 { workoutId = nil } })) {
            if let workoutId { ProgressaWorkoutDetail(workoutId: workoutId) }
        }
        .sheet(item: $choosing) { choice in
            MatchExercisesView(choice: choice) { matches in Task { await start(choice.training, matches) } }
        }
        .sheet(isPresented: $moving) { if let session { MoveSessionView(session: session) { sessionId = $0 } } }
        .sheet(isPresented: $recording) { if let session { recorder(plans.library.training(for: session)) } }
        .sheet(isPresented: Binding(get: { importAround != nil }, set: { if !$0 { importAround = nil } })) {
            ProgressaHealthSessionPicker(around: importAround ?? .now, title: "Import from Health") { health in
                guard let id = await model.importHealthSession(health) else { return false }
                workoutId = id
                return true
            }
        }
        .confirmationDialog("Remove this session from your calendar?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { plans.remove(sessionId: sessionId); dismiss() }
        } message: { Text("The plan itself does not change.") }
        .task { await loadLastTime() }
    }

    private func menu(_ training: PlannedTraining) -> some View {
        Menu {
            Button { moving = true } label: { Label("Move to another day", systemImage: "calendar") }
            Button { plans.saveTemplate(training, name: training.title); savedTemplate = true } label: { Label("Save as template", systemImage: "doc.on.doc") }.disabled(savedTemplate)
            Button(role: .destructive) { confirmingRemove = true } label: { Label("Remove from calendar", systemImage: "trash") }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel("Session options")
    }

    @ViewBuilder private func content(_ session: ScheduledSession, _ training: PlannedTraining) -> some View {
        Section {
            VStack(alignment: .leading, spacing: PGSpacing.xs) {
                PGSectionLabel(planDateText(session.date))
                Text(training.title).font(PGFont.title()).foregroundStyle(PGColor.ink)
                Text(training.subtitle).font(PGFont.caption()).foregroundStyle(PGColor.muted)
                if savedTemplate { Label("Saved as template", systemImage: "checkmark").font(PGFont.caption()).foregroundStyle(PGColor.success) }
            }
        }
        .pgPlainRow()
        Section { actions(session, training) } footer: {
            Text("This is a plan. It is logged only when you start it.").foregroundStyle(PGColor.muted)
        }
        .pgPlainRow()
        if let target = training.runTarget {
            Section { RunTargetView(target: target).padding(.vertical, PGSpacing.sm) } header: { Text("Target").pgHeader() }
        }
        if !training.exercises.isEmpty {
            Section {
                ForEach(training.exercises) { exercise in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.exerciseName).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                        Text(exercise.targetLabel).font(PGFont.captionBold()).foregroundStyle(PGColor.muted)
                        if let last = lastTime[exercise.exerciseName] { Text("Last time: \(last)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                        if let notes = exercise.notes, !notes.isEmpty { Text(notes).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                    }
                    .padding(.vertical, 4)
                }
            } header: { Text("Exercises").pgHeader() }
        }
        if let notes = training.notes, !notes.isEmpty { Section { Text(notes) } header: { Text("Notes").pgHeader() } }
        if let planId = training.planId, plans.library.plan(planId) != nil {
            Section { NavigationLink(value: PlanRoute.plan(planId)) { PGNavRow(title: "Open plan", systemImage: "calendar") } }
        }
    }

    @ViewBuilder private func actions(_ session: ScheduledSession, _ training: PlannedTraining) -> some View {
        if !training.kind.isEndurance {
            if let active = model.activeWorkout {
                Button("Continue \(active.title)") { workoutId = active.id }.buttonStyle(.pgPrimary)
                Text("Finish this workout before you start a planned one.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
            } else {
                Button { Task { await prepare(training) } } label: {
                    HStack { if starting { ProgressView().tint(PGColor.onAccent) }; Label("Start workout", systemImage: "play.fill") }
                }
                .buttonStyle(.pgPrimary).disabled(starting || model.isChangingWorkout)
            }
        }
        if let target = training.runTarget, training.kind != .strength {
            let label = training.kind == .cycling ? "Record ride" : "Record run"
            if target.indoor == true {
                Text("Record this indoor session with your watch or trainer, then import it from Apple Health in Workouts.")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            } else if training.kind == .hybrid {
                Button { recording = true } label: { Label(label, systemImage: "location.fill") }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
            } else {
                Button { recording = true } label: { Label(label, systemImage: "location.fill") }.buttonStyle(.pgPrimary)
            }
            if #available(iOS 17.0, *), !ProcessInfo.processInfo.isiOSAppOnMac {
                Button { Task { watchStatus = await PlanWatchWorkout.schedule(training, on: session.date) } } label: { Label("Send to Apple Watch", systemImage: "applewatch") }
                    .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                if let watchStatus { Text(watchStatus).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
            }
        } else if training.kind.isEndurance {
            Button { recording = true } label: { Label("Record", systemImage: "location.fill") }.buttonStyle(.pgPrimary)
        }
    }

    private func recorder(_ training: PlannedTraining) -> some View {
        WorkoutRecordingView(
            activity: training.kind == .cycling ? .cycle : .run,
            target: training.runTarget.map { ([$0.shortSummary] + $0.targetLabels).filter { !$0.isEmpty }.joined(separator: " · ") }
        ) { start in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(800))
                importAround = start
            }
        }
    }

    private func prepare(_ training: PlannedTraining) async {
        starting = true
        defer { starting = false }
        do {
            let matches = try await model.matchExercises(training.exercises.map(\.exerciseName))
            if training.exercises.contains(where: { matches[$0.exerciseName] == nil }) { choosing = ExerciseChoice(training: training, matches: matches) }
            else { await start(training, matches) }
        } catch { model.message = "Starting a planned workout needs a connection. You can still read the plan." }
    }

    private func start(_ training: PlannedTraining, _ matches: [String: ProgressaExerciseLibraryItem]) async {
        starting = true
        defer { starting = false }
        if let id = await model.startPlannedWorkout(training, exercises: matches) { workoutId = id }
    }

    /// Extra information, so it stays away quietly without a connection.
    private func loadLastTime() async {
        guard let session, let matches = try? await model.matchExercises(plans.library.training(for: session).exercises.map(\.exerciseName)) else { return }
        for (name, exercise) in matches {
            let sets = await model.previousSetStructure(exerciseId: exercise.id).filter { !$0.isWarmup }
            let text = sets.compactMap { set in
                set.reps.map { reps in set.weightKg.map { $0 > 0 ? "\(model.workoutWeightText($0)) × \(reps)" : "\(reps)" } ?? "\(reps)" }
            }
            if !text.isEmpty { lastTime[name] = text.joined(separator: ", ") }
        }
    }
}

private struct MoveSessionView: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    let session: ScheduledSession
    let onMoved: (String) -> Void
    @State private var date: Date

    init(session: ScheduledSession, onMoved: @escaping (String) -> Void) {
        self.session = session
        self.onMoved = onMoved
        _date = State(initialValue: session.date)
    }

    var body: some View {
        NavigationStack {
            PGForm { DatePicker("Date", selection: $date, displayedComponents: .date).datePickerStyle(.graphical) }
                .navigationTitle("Move session").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Move") { onMoved(plans.move(sessionId: session.id, to: date)); dismiss() } }
                }
        }
        .environment(\.pgTabBarInset, 0)
    }
}

struct ExerciseChoice: Identifiable {
    let id = UUID()
    let training: PlannedTraining
    let matches: [String: ProgressaExerciseLibraryItem]
}

/// Planned names that are not in the exercise library: pick the exercise that is meant, or add it.
private struct MatchExercisesView: View {
    private struct Name: Identifiable { let id: String }

    @EnvironmentObject private var model: ProgressaModel
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    let choice: ExerciseChoice
    let onReady: ([String: ProgressaExerciseLibraryItem]) -> Void
    @State private var chosen: [String: ProgressaExerciseLibraryItem] = [:]
    @State private var picking: Name?
    @State private var creating: String?

    private var missing: [String] {
        var seen = Set<String>()
        return choice.training.exercises.map(\.exerciseName).filter { choice.matches[$0] == nil && seen.insert($0).inserted }
    }

    var body: some View {
        NavigationStack {
            PGForm {
                ForEach(missing, id: \.self) { name in
                    Section {
                        if let exercise = chosen[name] {
                            Label(exercise.name, systemImage: "checkmark.circle.fill").foregroundStyle(PGColor.success)
                        }
                        Button("Choose an exercise") { picking = Name(id: name) }
                        if chosen[name] == nil {
                            Button("Add “\(name)” to my exercises") {
                                Task {
                                    creating = name
                                    if let created = await model.createCustomExercise(name: name, weightType: .standard) { chosen[name] = created }
                                    creating = nil
                                }
                            }
                            .disabled(creating != nil)
                        }
                    } header: { Text(name).pgHeader() }
                }
                Section {
                    Button("Start workout") { finish() }.buttonStyle(.pgPrimary).disabled(missing.contains { chosen[$0] == nil })
                } footer: {
                    Text(choice.training.planId == nil ? "These names are not in your exercises yet." : "These names are not in your exercises yet. An exercise you choose here is also used in the rest of the plan.")
                        .foregroundStyle(PGColor.muted)
                }
                .pgPlainRow()
            }
            .navigationTitle("Match exercises").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(item: $picking) { name in
                ProgressaExercisePicker(configureSets: false) { input in chosen[name.id] = input.exercise; picking = nil }
            }
        }
        .environment(\.pgTabBarInset, 0)
    }

    private func finish() {
        if let planId = choice.training.planId {
            for (name, exercise) in chosen where !PlannedWorkout.sameName(name, exercise.name) { plans.renameExercise(planId: planId, from: name, to: exercise.name) }
        }
        dismiss()
        onReady(choice.matches.merging(chosen) { _, new in new })
    }
}
