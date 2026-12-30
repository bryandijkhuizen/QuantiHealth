import SwiftUI

// MARK: New plan

struct NewPlanView: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var weeks = 4
    @State private var days = (1...3).map { NewPlanView.emptyDay($0) }
    @State private var note = ""
    @State private var editing: EditedPlanDay?
    @State private var schedulingPlan: TrainingPlan?

    private static func emptyDay(_ index: Int) -> PlanDay {
        PlanDay(id: UUID().uuidString, week: 1, index: index, name: "Day \(index)", kind: .strength, runTarget: nil, notes: nil, exercises: [])
    }

    var body: some View {
        NavigationStack {
            PGForm {
                Section {
                    TextField("Name, such as Push / Pull / Legs", text: $name)
                    Stepper("\(weeks) week\(weeks == 1 ? "" : "s")", value: $weeks, in: 1...16)
                    Stepper("\(days.count) session\(days.count == 1 ? "" : "s") a week", value: Binding(
                        get: { days.count },
                        set: { count in
                            while days.count < count { days.append(Self.emptyDay(days.count + 1)) }
                            if days.count > count { days.removeLast(days.count - count) }
                        }
                    ), in: 1...7)
                }
                Section {
                    ForEach(days) { day in
                        Button { editing = EditedPlanDay(day: day, isNew: false) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(day.name).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                                    Text(day.exercises.isEmpty ? "Add exercises" : day.summary)
                                        .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(PGFont.captionBold()).foregroundStyle(PGColor.muted)
                            }
                        }
                    }
                } header: { Text("Days").pgHeader() } footer: {
                    Text("These days repeat every week. You can change separate weeks later.").foregroundStyle(PGColor.muted)
                }
                Section {
                    TextField("Such as: add 1 rep per set each week", text: $note, axis: .vertical).lineLimit(2...5)
                } header: { Text("Progression (optional)").pgHeader() }
                Section {
                    Button("Save and schedule") { schedulingPlan = save() }.buttonStyle(.pgPrimary).disabled(cleanName.isEmpty)
                }
                .pgPlainRow()
            }
            .navigationTitle("New plan").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() }.disabled(cleanName.isEmpty) }
            }
            .sheet(item: $editing) { edited in
                PlanDayEditor(planId: nil, edited: edited) { day in
                    if let index = days.firstIndex(where: { $0.id == day.id }) { days[index] = day }
                }
            }
            .sheet(item: $schedulingPlan, onDismiss: { dismiss() }) { SchedulePlanView(plan: $0) }
        }
        .environment(\.pgTabBarInset, 0)
        .interactiveDismissDisabled(!cleanName.isEmpty)
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    @discardableResult
    private func save() -> TrainingPlan {
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let plan = TrainingPlan(
            id: UUID().uuidString, name: cleanName, type: .strength, weeksCount: weeks, sessionsPerWeek: days.count,
            progressionNote: cleanNote.isEmpty ? nil : cleanNote, status: .draft, source: .app, sourceClient: nil,
            createdAt: PlansModel.now, reviewedAt: PlansModel.now,
            days: (1...weeks).flatMap { week in days.map { $0.copy(week: week) } }
        )
        plans.add(plan)
        return plan
    }
}

// MARK: Name, length and note of a plan

struct EditPlanView: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    let plan: TrainingPlan
    @State private var name: String
    @State private var weeks: Int
    @State private var note: String

    init(plan: TrainingPlan) {
        self.plan = plan
        _name = State(initialValue: plan.name)
        _weeks = State(initialValue: plan.weeksCount)
        _note = State(initialValue: plan.progressionNote ?? "")
    }

    var body: some View {
        NavigationStack {
            PGForm {
                Section {
                    TextField("Name", text: $name)
                    Stepper("\(weeks) week\(weeks == 1 ? "" : "s")", value: $weeks, in: 1...max(16, plan.weeksCount))
                } footer: {
                    if weeks > plan.weeksCount { Text("New weeks start as a copy of week \(plan.weeksCount). Reschedule the plan to put them on your calendar.").foregroundStyle(PGColor.muted) }
                    if weeks < plan.weeksCount { Text("The last \(plan.weeksCount - weeks) week(s) and their planned sessions are removed."
                        + (plans.wholePlan(plan.id)?.hasHiddenTraining(afterWeek: weeks) == true ? " This also counts for runs and rides, which Progressa does not show." : "")).foregroundStyle(PGColor.danger) }
                }
                Section { TextField("Progression", text: $note, axis: .vertical).lineLimit(2...6) } header: { Text("Progression").pgHeader() }
            }
            .navigationTitle("Edit plan").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(); dismiss() }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .environment(\.pgTabBarInset, 0)
    }

    private func save() {
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Changes the plan as it is now: a sync may have changed it while this screen was open.
        plans.update(plan.id) { plan in
            if weeks != plan.weeksCount { plan = plan.resized(toWeeks: weeks) }
            plan.name = cleanName
            plan.progressionNote = cleanNote.isEmpty ? nil : cleanNote
        }
    }
}

/// Changes to the whole plan. Days without strength are not on screen, so these leave them alone.
extension TrainingPlan {
    /// New weeks copy the strength days of the last week.
    func resized(toWeeks weeks: Int) -> TrainingPlan {
        var plan = self
        plan.days.removeAll { $0.week > weeks }
        let last = days(inWeek: weeksCount).filter(\.hasStrength)
        if weeks > weeksCount { for week in (weeksCount + 1)...weeks { plan.days += last.map { $0.copy(week: week) } } }
        plan.weeksCount = weeks
        plan.updateSessionsPerWeek()
        return plan
    }

    /// Saves a day; with `laterWeeks` the same day of every following week gets the same training.
    func saving(_ day: PlanDay, laterWeeks: Bool) -> TrainingPlan {
        var plan = self
        if let index = plan.days.firstIndex(where: { $0.id == day.id }) { plan.days[index].take(day, exercises: day.exercises) }
        else {
            var new = day
            new.index = plan.freeIndex(day.index, week: day.week)
            plan.days.append(new)
        }
        if laterWeeks, day.week < weeksCount {
            for week in (day.week + 1)...weeksCount {
                // A known day keeps its id, so its place on the calendar stays.
                if let index = plan.days.firstIndex(where: { $0.week == week && $0.index == day.index && $0.hasStrength }) {
                    plan.days[index].take(day, exercises: day.exercises.map { $0.copy() })
                } else if plan.days(inWeek: week).count < 7 { plan.days.append(day.copy(week: week, index: plan.freeIndex(day.index, week: week))) }
            }
        }
        plan.updateSessionsPerWeek()
        return plan
    }

    /// Of a day with a run after the exercises only the exercises go.
    func removing(_ day: PlanDay, laterWeeks: Bool) -> TrainingPlan {
        var plan = self
        func matches(_ other: PlanDay) -> Bool {
            other.id == day.id || (laterWeeks && other.week > day.week && other.index == day.index && other.hasStrength)
        }
        plan.days.removeAll { matches($0) && ($0.runTarget == nil || $0.kind == .strength) }
        for index in plan.days.indices where matches(plan.days[index]) { plan.days[index].exercises = [] }
        plan.updateSessionsPerWeek()
        return plan
    }

    private func freeIndex(_ wanted: Int, week: Int) -> Int {
        let taken = days(inWeek: week).map(\.index)
        return taken.contains(wanted) ? (taken.max() ?? 0) + 1 : wanted
    }

    mutating func updateSessionsPerWeek() {
        sessionsPerWeek = max(1, Dictionary(grouping: days, by: \.week).values.map(\.count).max() ?? sessionsPerWeek)
    }
}

private extension PlanDay {
    /// What the day editor changes; the kind and a run after the exercises stay.
    mutating func take(_ edited: PlanDay, exercises: [PlannedExercise]) {
        name = edited.name; notes = edited.notes; weekday = edited.weekday
        self.exercises = exercises
    }
}

// MARK: One day

struct EditedPlanDay: Identifiable {
    let day: PlanDay
    let isNew: Bool
    var id: String { day.id }
}

/// Edits one day of a plan. Without a plan id (a plan that is still being made) `onSave` gets the day.
struct PlanDayEditor: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    let planId: String?
    let isNew: Bool
    var onSave: ((PlanDay) -> Void)?
    @State private var day: PlanDay
    @State private var laterWeeks = false
    @State private var pickingExercise = false
    @State private var copyingWorkout = false
    @State private var confirmingDelete = false

    init(planId: String?, edited: EditedPlanDay, onSave: ((PlanDay) -> Void)? = nil) {
        self.planId = planId
        self.isNew = edited.isNew
        self.onSave = onSave
        var day = edited.day
        day.exercises.sort { $0.order < $1.order }
        _day = State(initialValue: day)
    }

    private var hasLaterWeeks: Bool { planId.flatMap { plans.library.plan($0) }.map { day.week < $0.weeksCount } ?? false }

    var body: some View {
        NavigationStack {
            PGForm {
                Section {
                    TextField("Name, such as Legs", text: $day.name)
                    Picker("Weekday", selection: $day.weekday) {
                        Text("Any day").tag(nil as String?)
                        ForEach(Array(PlanDay.weekdayKeys.enumerated()), id: \.element) { index, key in Text(Calendar.planWeekdays[index]).tag(Optional(key)) }
                    }
                }
                exercises
                Section { TextField("Notes", text: Binding(get: { day.notes ?? "" }, set: { day.notes = $0.isEmpty ? nil : $0 }), axis: .vertical).lineLimit(2...6) } header: { Text("Notes").pgHeader() }
                if hasLaterWeeks {
                    Section { Toggle("Also use this in later weeks", isOn: $laterWeeks) } footer: {
                        Text("Replaces this day in every week after week \(day.week).").foregroundStyle(PGColor.muted)
                    }
                }
                if planId != nil, !isNew {
                    Section { Button("Remove this day", role: .destructive) { confirmingDelete = true } }
                }
            }
            .navigationTitle(isNew ? "New day" : "Edit day").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(); dismiss() }.disabled(day.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(isPresented: $pickingExercise) {
                ProgressaExercisePicker(configureSets: false) { input in
                    day.exercises.append(PlannedExercise(id: UUID().uuidString, order: day.exercises.count, exerciseName: input.exercise.name,
                                                         targetSets: 3, repRangeLow: 8, repRangeHigh: 10, targetRIR: 2))
                    pickingExercise = false
                }
            }
            .sheet(isPresented: $copyingWorkout) { CopyWorkoutSheet { day.exercises = $0 } }
            .confirmationDialog("Remove this day?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button(laterWeeks ? "Remove from this and later weeks" : "Remove day", role: .destructive) {
                    if let planId { plans.remove(day, planId: planId, laterWeeks: laterWeeks) }
                    dismiss()
                }
            } message: { Text("Its planned sessions are removed too.") }
        }
        .environment(\.pgTabBarInset, 0)
    }

    private var exercises: some View {
        Section {
            ForEach($day.exercises) { $exercise in PlannedExerciseEditor(exercise: $exercise) }
                .onDelete { day.exercises.remove(atOffsets: $0) }
                .onMove { day.exercises.move(fromOffsets: $0, toOffset: $1) }
            Button { pickingExercise = true } label: { Label("Add exercise", systemImage: "plus") }
            Button { copyingWorkout = true } label: { Label("Copy from a workout", systemImage: "doc.on.doc") }
        } header: {
            HStack { Text("Exercises").pgHeader(); Spacer(); if day.exercises.count > 1 { EditButton().font(PGFont.captionBold()).textCase(nil) } }
        }
    }

    private func save() {
        for index in day.exercises.indices { day.exercises[index].order = index }
        day.name = day.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let onSave { onSave(day); return }
        if let planId { plans.save(day, planId: planId, laterWeeks: laterWeeks) }
    }
}

private struct PlannedExerciseEditor: View {
    @Binding var exercise: PlannedExercise

    var body: some View {
        DisclosureGroup {
            Stepper("Sets: \(exercise.targetSets)", value: $exercise.targetSets, in: 1...20)
            Stepper("Reps from: \(exercise.repRangeLow)", value: Binding(
                get: { exercise.repRangeLow },
                set: { exercise.repRangeLow = $0; if let high = exercise.repRangeHigh, high < $0 { exercise.repRangeHigh = $0 } }
            ), in: 1...100)
            Stepper("Reps to: \(exercise.repRangeHigh ?? exercise.repRangeLow)", value: Binding(
                get: { exercise.repRangeHigh ?? exercise.repRangeLow }, set: { exercise.repRangeHigh = max($0, exercise.repRangeLow) }
            ), in: 1...100)
            Picker("RIR", selection: $exercise.targetRIR) {
                Text("None").tag(nil as Int?)
                ForEach(0...10, id: \.self) { Text("\($0)").tag(Optional($0)) }
            }
            TextField("Note", text: Binding(get: { exercise.notes ?? "" }, set: { exercise.notes = $0.isEmpty ? nil : $0 }))
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.exerciseName).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                Text(exercise.targetLabel).font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
        }
    }
}

/// Takes the exercises and number of sets of a logged workout, not what was lifted.
private struct CopyWorkoutSheet: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    let onPick: ([PlannedExercise]) -> Void
    @State private var loadingId: String?
    @State private var emptyId: String?

    var body: some View {
        NavigationStack {
            PGList {
                if model.workouts.isEmpty { Text("No workouts yet.").foregroundStyle(PGColor.muted) }
                ForEach(model.workouts.prefix(50)) { workout in
                    Button { Task { await pick(workout) } } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(workout.title).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                                Text(emptyId == workout.id ? "This workout has no exercises" : workout.createdAt.formatted(date: .abbreviated, time: .omitted))
                                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                            }
                            Spacer()
                            if loadingId == workout.id { ProgressView() }
                        }
                    }
                    .disabled(loadingId != nil)
                }
            }
            .navigationTitle("Copy from a workout").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .environment(\.pgTabBarInset, 0)
    }

    private func pick(_ workout: ProgressaWorkout) async {
        if workout.exercises.isEmpty {
            loadingId = workout.id
            await model.refreshWorkout(id: workout.id)
            loadingId = nil
        }
        let exercises = model.workouts.first { $0.id == workout.id }?.exercises ?? []
        guard !exercises.isEmpty else { emptyId = workout.id; return }
        onPick(exercises.enumerated().map { index, exercise in
            let sets = exercise.sets.filter { !$0.isWarmup }
            let reps = sets.compactMap(\.reps).filter { $0 > 0 }
            return PlannedExercise(id: UUID().uuidString, order: index, exerciseName: exercise.name, targetSets: max(sets.count, 1),
                                   repRangeLow: reps.min() ?? 8, repRangeHigh: reps.max())
        })
        dismiss()
    }
}

// MARK: Schedule

/// Schedules the whole plan, so runs and rides in it get their dates too, and shows the strength part.
struct SchedulePlanView: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pgAccent) private var accent
    let plan: TrainingPlan
    @State private var start: Date
    @State private var weekdays: Set<Int>
    @State private var skipBusyDays = true

    init(plan: TrainingPlan) {
        self.plan = plan
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        let today = Calendar.current.startOfDay(for: .now)
        let suggested = plan.startDate.flatMap(formatter.date(from:))
        // With fixed weekdays a start halfway the week would drop days of week 1, so begin on a Monday.
        let daysToMonday = PlanScheduler.fixedWeekdays(plan) == nil ? 0 : (7 - PlanScheduler.weekdayIndex(today, calendar: .current)) % 7
        let first = Calendar.current.date(byAdding: .day, value: daysToMonday, to: today) ?? today
        _start = State(initialValue: suggested.map { $0 >= today ? $0 : first } ?? first)
        _weekdays = State(initialValue: PlanScheduler.fixedWeekdays(plan) ?? PlanScheduler.defaultWeekdays(count: plan.sessionsPerWeek))
    }

    private var isFixed: Bool { PlanScheduler.fixedWeekdays(plan) != nil }

    private var sessions: [ScheduledSession] {
        let others = plans.library.sessions.filter { $0.planId != plan.id }.map { Calendar.current.startOfDay(for: $0.date) }
        let busyDays = Set(others)
        return PlanScheduler.sessions(for: plan, start: start, weekdays: weekdays, busy: { skipBusyDays && busyDays.contains($0) })
    }

    var body: some View {
        let sessions = sessions
        let strengthDays = plan.days.filter(\.hasStrength)
        let shown = sessions.filter { session in strengthDays.contains { session.source == .plan(planId: plan.id, dayId: $0.id) } }
        NavigationStack {
            PGForm {
                Section {
                    DatePicker("Start on", selection: $start, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                    if !isFixed {
                        VStack(alignment: .leading, spacing: PGSpacing.sm) {
                            Text("Training days")
                            HStack(spacing: 6) { ForEach(0..<7, id: \.self) { weekdayButton($0) } }
                        }
                        .padding(.vertical, PGSpacing.xs)
                        Toggle("Skip days that already have a session", isOn: $skipBusyDays)
                    }
                } footer: {
                    let notes = [isFixed ? "This plan sets its own weekdays. Days before the start date are left out." : nil,
                                 plan.hasHiddenTraining() ? "Runs and rides in this plan get a date too. Progressa does not show them." : nil].compactMap { $0 }
                    if !notes.isEmpty { Text(notes.joined(separator: " ")).foregroundStyle(PGColor.muted) }
                }
                Section {
                    ForEach(shown.prefix(6)) { session in
                        LabeledContent(planDateText(session.date), value: plan.days.first { session.source == .plan(planId: plan.id, dayId: $0.id) }?.name ?? "")
                    }
                    if shown.count > 6 { Text("and \(shown.count - 6) more, until \(planDateText(shown.last?.date ?? start))").foregroundStyle(PGColor.muted) }
                } header: { Text("Preview").pgHeader() }
                Section {
                    Button("Add \(shown.count) session\(shown.count == 1 ? "" : "s") to calendar") {
                        plans.schedule(planId: plan.id, sessions: sessions)
                        dismiss()
                    }
                    .buttonStyle(.pgPrimary).disabled(shown.isEmpty)
                } footer: {
                    Text("This only plans. Nothing is logged until you start a workout. Upcoming sessions of this plan are replaced.").foregroundStyle(PGColor.muted)
                }
                .pgPlainRow()
            }
            .navigationTitle("Schedule").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .environment(\.pgTabBarInset, 0)
    }

    private func weekdayButton(_ index: Int) -> some View {
        let selected = weekdays.contains(index)
        return Button(String(Calendar.planWeekdays[index].prefix(1))) {
            if !selected { weekdays.insert(index) } else if weekdays.count > 1 { weekdays.remove(index) }
        }
        .buttonStyle(.plain)
        .font(PGFont.headline())
        .foregroundStyle(selected ? PGColor.onAccent : PGColor.ink)
        .frame(maxWidth: .infinity, minHeight: PGMetrics.minTouchTarget)
        .background(selected ? accent.color : PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
        .accessibilityLabel(Calendar.planWeekdays[index])
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
