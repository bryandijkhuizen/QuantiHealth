import SwiftUI

/// Which field of which set is being edited — identifies a field across the whole screen so
/// a single @FocusState can drive both the TextFields and the keyboard accessory bar.
fileprivate enum ActiveSetField: Hashable {
    case kg(UUID), reps(UUID), rir(UUID)

    var setId: UUID {
        switch self {
        case .kg(let id), .reps(let id), .rir(let id): return id
        }
    }
}

/// ActiveWorkout: header with start time + running timer, Apple Watch recording notice,
/// exercise card with set table (Set, Previous, kg, Reps, RIR). Deel C "Sets invullen op de
/// iPhone": every field is directly editable — tap opens the numeric keyboard with a
/// −/+/Next field/Done accessory bar, no separate expand step — plus swipe-to-delete per
/// set, Add set, collapsed upcoming exercises, dashed Add exercise, bottom bar: rest timer +
/// Finish workout.
struct RDActiveWorkoutScreen: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var watchSettingsStore: WatchAppSettingsStore
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var showingAddExercise = false
    @State private var now = Date()

    @FocusState private var focusedField: ActiveSetField?
    // Raw text being typed, kept separate from the committed Double/Int in ActiveSetDraft so
    // a half-typed decimal ("30.") isn't reformatted back to "30" on every keystroke. A field
    // is only in here while actively being edited; it's removed once committed.
    @State private var editingText: [ActiveSetField: String] = [:]
    @State private var fieldErrors: [ActiveSetField: String] = [:]

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                appleWatchNotice
                ForEach(Array(session.exercises.enumerated()), id: \.element.id) { index, exercise in
                    if index == 0 {
                        activeExerciseCard(exercise, index: index)
                    } else {
                        upcomingRow(exercise)
                    }
                }
                Button { showingAddExercise = true } label: {
                    Label("Add exercise", systemImage: "plus").font(RDFont.bodyBold())
                        .foregroundStyle(RDColor.primaryTintText)
                        .frame(maxWidth: .infinity).frame(height: RDMetrics.primaryButtonHeight)
                        .overlay {
                            RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous)
                                .strokeBorder(RDColor.dashedBorder, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                        }
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 130)
        }
        .background(RDColor.background)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { path.removeLast(path.count) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Back to Today")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingAddExercise = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add exercise")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Button { adjustFocusedField(by: -1) } label: { Image(systemName: "minus") }
                    .disabled(focusedField == nil)
                Button { adjustFocusedField(by: 1) } label: { Image(systemName: "plus") }
                    .disabled(focusedField == nil)
                Spacer()
                Button("Next field") { moveToNextField() }
                    .disabled(focusedField == nil)
                Button("Done") { commitFocusedFieldAndDismiss() }
            }
        }
        .safeAreaInset(edge: .top) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Started \(session.startedAt.formatted(date: .omitted, time: .shortened))").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    Text(session.workout?.title ?? "Workout").font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(elapsedLabel).font(RDFont.sized(28, .heavy)).foregroundStyle(RDColor.primaryText).monospacedDigit()
                    Text("\(session.totalSetsLogged) sets logged").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            .padding(.horizontal, RDSpacing.lg).padding(.top, RDSpacing.sm).padding(.bottom, RDSpacing.xs)
            .background(RDColor.background)
        }
        .safeAreaInset(edge: .bottom) {
            RDBottomActionBar {
                HStack(spacing: RDSpacing.md) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("REST").font(RDFont.sized(11, .semibold)).foregroundStyle(RDColor.muted)
                        Text(restLabel).font(RDFont.sized(18, .heavy)).foregroundStyle(RDColor.ink).monospacedDigit()
                    }
                    .padding(.horizontal, RDSpacing.lg).frame(height: RDMetrics.primaryButtonHeight)
                    .background(RDColor.background, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                    .onTapGesture { session.startRest(seconds: watchSettingsStore.settings.restTimerSeconds) }
                    RDButton(title: "Finish workout", systemImage: "checkmark", style: .primary, size: .large) {
                        path.append(RDTrainingRoute.finish)
                    }
                }
            }
        }
        .onReceive(timer) {
            now = $0
            // Ending from the watch's own End button doesn't otherwise tell this screen
            // anything — it would just keep ticking forever with no idea the workout was
            // already over. Route to the same Finish screen a manual tap would.
            if PhoneWorkoutMirroringService.shared.endedRemotely {
                PhoneWorkoutMirroringService.shared.endedRemotely = false
                path.append(RDTrainingRoute.finish)
            }
        }
        .onChange(of: focusedField) { oldValue, _ in
            // Commit whatever was being typed the moment focus leaves that field — covers
            // both "Next field"/"Done" (which also commit explicitly, harmlessly re-running
            // this) and just tapping elsewhere on the screen without using the toolbar.
            if let oldValue { commitField(oldValue) }
        }
        .sheet(isPresented: $showingAddExercise) { RDAddExerciseScreen(session: session) }
    }

    private var elapsedLabel: String {
        let seconds = max(0, Int(now.timeIntervalSince(session.startedAt)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
    private var restLabel: String {
        guard let end = session.restEndDate else { return "—" }
        let remaining = max(0, Int(end.timeIntervalSince(now)))
        return String(format: "%d:%02d", remaining / 60, remaining % 60)
    }

    private var appleWatchNotice: some View {
        HStack(spacing: RDSpacing.md) {
            Image(systemName: "heart.fill").foregroundStyle(RDColor.health)
            Text(recordingNoticeText).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
        }
        .padding(.horizontal, RDSpacing.md).padding(.vertical, RDSpacing.sm)
        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous))
    }

    /// "Recording on Apple Watch · ♥ 112 bpm · 140 kcal" (live) while a watch is mirroring,
    /// "Recording on iPhone" for the no-watch fallback, or the original static copy before
    /// either has started (e.g. the very first instant after Start, before the handshake).
    private var recordingNoticeText: String {
        let mirroring = PhoneWorkoutMirroringService.shared
        if mirroring.isRecordingOnWatch {
            var parts = ["Recording on Apple Watch"]
            if let bpm = mirroring.heartRateBpm { parts.append("♥ \(Int(bpm)) bpm") }
            if mirroring.activeEnergyKcal > 0 { parts.append("\(Int(mirroring.activeEnergyKcal)) kcal") }
            return parts.joined(separator: " · ")
        }
        if mirroring.isRecordingOnPhone { return "Recording on iPhone" }
        if UserDefaults.standard.object(forKey: "recordWithAppleWatch") as? Bool == false {
            return "Not recording in Apple Health · link your own workout afterwards"
        }
        return "Apple Watch is recording · links automatically when you finish"
    }

    private func upcomingRow(_ exercise: ActiveExercise) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Text("\(exercise.sets.count) set\(exercise.sets.count == 1 ? "" : "s") planned" + (exercise.previousSets.first.map { " · last \($0)" } ?? ""))
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            Spacer()
            Image(systemName: "chevron.down").foregroundStyle(RDColor.muted)
        }
        .padding(RDSpacing.md)
        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
    }

    private func activeExerciseCard(_ exercise: ActiveExercise, index: Int) -> some View {
        RDCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                    Text([exercise.muscleGroup, exercise.weightType.capitalized].compactMap { $0 }.joined(separator: " · "))
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
            }
            HStack(spacing: RDSpacing.sm) {
                header("Set", width: 36)
                header("Previous", width: nil, align: .leading)
                header(kgHeaderTitle(exercise.weightType), width: 64)
                header("Reps", width: 56)
                header("RIR", width: 52)
            }
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { setIndex, set in
                ActiveSetRow(
                    set: set,
                    setNumber: setIndex + 1,
                    previous: exercise.previousSets.indices.contains(setIndex) ? exercise.previousSets[setIndex] : nil,
                    focusedField: $focusedField,
                    editingText: $editingText,
                    fieldErrors: fieldErrors,
                    onFillFromPrevious: { fillFromPrevious(exerciseIndex: index, setIndex: setIndex) },
                    onDelete: { Task { await session.removeSet(exerciseIndex: index, setIndex: setIndex, model: model) } }
                )
            }
            RDButton(title: "Add set", systemImage: "plus", style: .tint, size: .compact) { session.addSet(exerciseIndex: index) }
        }
    }

    /// "BW + x" for a bodyweight-plus-added-weight exercise, "BW − x" for an assisted
    /// machine (Deel C); every other exercise keeps the plain "kg" header.
    private func kgHeaderTitle(_ weightType: String) -> String {
        switch weightType {
        case "bodyweight": return "BW +"
        case "assisted": return "BW −"
        default: return "kg"
        }
    }

    private func header(_ title: String, width: CGFloat?, align: HorizontalAlignment = .center) -> some View {
        Text(title.uppercased())
            .font(RDFont.sized(11, .bold)).foregroundStyle(RDColor.muted)
            .frame(width: width, alignment: align == .center ? .center : .leading)
    }

    private func locate(_ setId: UUID) -> (exerciseIndex: Int, setIndex: Int)? {
        for (exerciseIndex, exercise) in session.exercises.enumerated() {
            if let setIndex = exercise.sets.firstIndex(where: { $0.id == setId }) {
                return (exerciseIndex, setIndex)
            }
        }
        return nil
    }

    /// "Previous-kolom toont de waarde van de vorige keer; tik erop vult die set in." —
    /// `previous` is formatted "30 × 6" (ActiveWorkoutSession.previousSets), no RIR.
    private func fillFromPrevious(exerciseIndex: Int, setIndex: Int) {
        guard session.exercises.indices.contains(exerciseIndex),
              session.exercises[exerciseIndex].previousSets.indices.contains(setIndex) else { return }
        let previous = session.exercises[exerciseIndex].previousSets[setIndex]
        let parts = previous.split(separator: "×").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let weight = Double(parts[0]), let reps = Int(parts[1]) else { return }
        update(exerciseIndex: exerciseIndex, setIndex: setIndex) { $0.weightKg = weight; $0.reps = reps }
    }

    private func commitField(_ field: ActiveSetField) {
        guard let raw = editingText[field], let location = locate(field.setId) else { return }
        switch field {
        case .kg:
            switch ActiveSetFieldValidation.validatedKg(raw) {
            case .success(let value):
                fieldErrors[field] = nil; editingText[field] = nil
                update(exerciseIndex: location.exerciseIndex, setIndex: location.setIndex) { $0.weightKg = value }
            case .failure(let message): fieldErrors[field] = message
            }
        case .reps:
            switch ActiveSetFieldValidation.validatedReps(raw) {
            case .success(let value):
                fieldErrors[field] = nil; editingText[field] = nil
                update(exerciseIndex: location.exerciseIndex, setIndex: location.setIndex) { $0.reps = value }
            case .failure(let message): fieldErrors[field] = message
            }
        case .rir:
            switch ActiveSetFieldValidation.validatedRir(raw) {
            case .success(let value):
                fieldErrors[field] = nil; editingText[field] = nil
                update(exerciseIndex: location.exerciseIndex, setIndex: location.setIndex) { $0.rir = value }
            case .failure(let message): fieldErrors[field] = message
            }
        }
    }

    private func commitFocusedFieldAndDismiss() {
        if let field = focusedField { commitField(field) }
        focusedField = nil
    }

    /// "Next field" bar button: commits the current field, then moves kg → reps → RIR →
    /// the next set's kg — or dismisses the keyboard after the last field of the last set.
    private func moveToNextField() {
        guard let current = focusedField else { return }
        commitField(current)
        guard let location = locate(current.setId) else { focusedField = nil; return }
        switch current {
        case .kg(let id): focusedField = .reps(id)
        case .reps(let id): focusedField = .rir(id)
        case .rir:
            let sets = session.exercises[location.exerciseIndex].sets
            if sets.indices.contains(location.setIndex + 1) {
                focusedField = .kg(sets[location.setIndex + 1].id)
            } else {
                focusedField = nil
            }
        }
    }

    /// −/+ bar buttons: kg steps 2.5, reps steps 1, RIR steps 0.5 (Deel C's watch Log Set
    /// step sizes, reused here for consistency). Adjusts whatever's being typed, not yet the
    /// committed value — the per-exercise kg step override the watch spec mentions (e.g. 1 kg
    /// for dumbbells) needs exercise-level settings storage the API doesn't have yet, so this
    /// uses the one fixed step for every exercise.
    private func adjustFocusedField(by direction: Double) {
        guard let field = focusedField, let location = locate(field.setId) else { return }
        let set = session.exercises[location.exerciseIndex].sets[location.setIndex]
        switch field {
        case .kg:
            let current = editingText[field].flatMap(ActiveSetFieldValidation.parseDecimal) ?? set.weightKg
            editingText[field] = ActiveSetFieldValidation.format(max(0, min(500, current + direction * 2.5)))
        case .reps:
            let current = editingText[field].flatMap(ActiveSetFieldValidation.parseDecimal).flatMap(ActiveSetFieldValidation.wholeNumber) ?? set.reps
            editingText[field] = "\(max(0, min(100, current + Int(direction))))"
        case .rir:
            let current = editingText[field].flatMap(ActiveSetFieldValidation.parseDecimal) ?? (set.rir ?? 0)
            editingText[field] = ActiveSetFieldValidation.format(max(0, min(10, current + direction * 0.5)))
        }
    }

    private func update(exerciseIndex: Int, setIndex: Int, _ change: (inout ActiveSetDraft) -> Void) {
        guard session.exercises.indices.contains(exerciseIndex), session.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        change(&session.exercises[exerciseIndex].sets[setIndex])
        Task { await session.commitSet(exerciseIndex: exerciseIndex, setIndex: setIndex, model: model) }
    }
}

/// One editable set row: tap any of kg/reps/RIR for the numeric keyboard (accessory bar is
/// the screen-level .keyboard toolbar, driven by `focusedField`), tap Previous to copy it in,
/// swipe left to reveal Delete. Its own `dragOffset` is why this is a separate view — each
/// row needs independent swipe state, which a shared dictionary on the parent would make
/// needlessly fiddly to keep in sync with ForEach's diffing.
private struct ActiveSetRow: View {
    let set: ActiveSetDraft
    let setNumber: Int
    let previous: String?
    var focusedField: FocusState<ActiveSetField?>.Binding
    @Binding var editingText: [ActiveSetField: String]
    let fieldErrors: [ActiveSetField: String]
    let onFillFromPrevious: () -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGFloat = 0
    private let deleteWidth: CGFloat = 72

    private var kgField: ActiveSetField { .kg(set.id) }
    private var repsField: ActiveSetField { .reps(set.id) }
    private var rirField: ActiveSetField { .rir(set.id) }
    private var rowError: String? { fieldErrors[kgField] ?? fieldErrors[repsField] ?? fieldErrors[rirField] }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash").font(RDFont.sized(13, .bold)).foregroundStyle(RDColor.background)
            }
            .frame(width: deleteWidth, height: 44)
            .background(RDColor.destructive, in: RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: RDSpacing.sm) {
                    Text("\(setNumber)").font(RDFont.bodyBold()).foregroundStyle(RDColor.mutedAlt).frame(width: 36)
                    Button(action: onFillFromPrevious) {
                        Text(previous ?? "—").font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(previous == nil)
                    field(kgField, width: 64)
                    field(repsField, width: 56)
                    field(rirField, width: 52)
                }
                if let rowError {
                    Text(rowError).font(RDFont.sized(10, .semibold)).foregroundStyle(RDColor.destructive)
                }
            }
            .padding(.vertical, RDSpacing.xs)
            .background(RDColor.background)
            .offset(x: dragOffset)
            .gesture(
                DragGesture(minimumDistance: 15)
                    .onChanged { value in
                        guard value.translation.width < 0 else { return }
                        dragOffset = max(value.translation.width, -deleteWidth)
                    }
                    .onEnded { value in
                        withAnimation(.snappy) {
                            dragOffset = value.translation.width < -deleteWidth / 2 ? -deleteWidth : 0
                        }
                    }
            )
        }
        .padding(.top, RDSpacing.xs)
        .overlay(alignment: .top) { RDRowDivider() }
    }

    private func field(_ fieldId: ActiveSetField, width: CGFloat) -> some View {
        TextField("", text: textBinding(for: fieldId))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.center)
            .focused(focusedField, equals: fieldId)
            .font(RDFont.sized(16, .bold))
            .foregroundStyle(fieldErrors[fieldId] == nil ? RDColor.ink : RDColor.destructive)
            .frame(width: width, height: 40)
            .background(RDColor.background, in: RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
            .overlay {
                if fieldErrors[fieldId] != nil {
                    RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous).strokeBorder(RDColor.destructive, lineWidth: 1.5)
                }
            }
    }

    private func textBinding(for field: ActiveSetField) -> Binding<String> {
        Binding(get: { editingText[field] ?? displayText(for: field) }, set: { editingText[field] = $0 })
    }

    private func displayText(for field: ActiveSetField) -> String {
        switch field {
        case .kg: return ActiveSetFieldValidation.format(set.weightKg)
        case .reps: return "\(set.reps)"
        case .rir: return set.rir.map(ActiveSetFieldValidation.format) ?? ""
        }
    }
}
