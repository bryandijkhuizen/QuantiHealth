import SwiftUI

/// The sets of one exercise: last time's set, weight, reps and RIR in one row each.
struct WorkoutSetTable: View {
    @EnvironmentObject private var model: ProgressaModel
    @ObservedObject var sets: SetEntryStore
    @ObservedObject var editor: SetFieldEditor
    let exercise: ProgressaExercise
    let workoutId: String
    let focus: FocusState<SetFieldEditor.Field?>.Binding
    let onDetails: (ProgressaWorkoutSet) -> Void

    var body: some View {
        let rows = sets.rows(for: exercise, in: workoutId)
        let previous = sets.previousSets(for: exercise, in: workoutId)
        if !rows.isEmpty {
            header(hasBase: rows.contains { $0.baseKg > 0 }).listRowSeparator(.hidden)
        }
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            WorkoutSetRow(
                sets: sets, editor: editor, row: row, index: index,
                previous: previous.indices.contains(index) ? previous[index] : nil,
                focus: focus,
                onDetails: { exercise.sets.first { $0.id == row.id }.map(onDetails) },
                onDelete: { delete(row) }
            )
            .swipeActions(edge: .trailing) { Button("Delete", role: .destructive) { delete(row) } }
        }
    }

    private func delete(_ row: SetRow) {
        if focus.wrappedValue?.rowId == row.id { focus.wrappedValue = nil }
        editor.forget(rowId: row.id)
        Task { await sets.remove(row) }
    }

    private func header(hasBase: Bool) -> some View {
        HStack(spacing: SetColumns.spacing) {
            Text("Set").frame(width: SetColumns.number)
            Text("Previous").frame(maxWidth: .infinity)
            Text(weightTitle(hasBase: hasBase)).frame(width: SetColumns.weight)
            Text("Reps").frame(width: SetColumns.reps)
            Text("RIR").frame(width: SetColumns.rir)
            Color.clear.frame(width: SetColumns.state, height: 1)
        }
        .font(PGFont.micro()).foregroundStyle(PGColor.muted).lineLimit(1).minimumScaleFactor(0.8)
        .listRowInsets(SetColumns.insets)
        .accessibilityHidden(true)
    }

    private func weightTitle(hasBase: Bool) -> String {
        switch exercise.weightType {
        case .bodyweight: return "BW + \(model.workoutWeightUnit)"
        case .assisted: return "BW − \(model.workoutWeightUnit)"
        case .standard: return hasBase ? "Added \(model.workoutWeightUnit)" : model.workoutWeightUnit
        }
    }
}

private enum SetColumns {
    static let spacing: CGFloat = 6
    static let number: CGFloat = 32
    static let weight: CGFloat = 66
    static let reps: CGFloat = 48
    static let rir: CGFloat = 46
    static let state: CGFloat = 28
    static let insets = EdgeInsets(top: 4, leading: PGSpacing.md, bottom: 4, trailing: PGSpacing.md)
}

private struct WorkoutSetRow: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.pgAccent) private var accent
    @ObservedObject var sets: SetEntryStore
    @ObservedObject var editor: SetFieldEditor
    let row: SetRow
    let index: Int
    let previous: ProgressaSetInput?
    let focus: FocusState<SetFieldEditor.Field?>.Binding
    let onDetails: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: SetColumns.spacing) {
                numberMenu
                previousButton
                field(.weight, width: SetColumns.weight, label: "Weight", placeholder: "–")
                field(.reps, width: SetColumns.reps, label: "Reps", placeholder: "0")
                field(.rir, width: SetColumns.rir, label: "Reps in reserve", placeholder: "–")
                stateButton
            }
            if let note { Text(note.text).font(PGFont.caption()).foregroundStyle(note.color) }
        }
        .listRowInsets(SetColumns.insets)
        .buttonStyle(.borderless)
    }

    /// The set number opens what is needed less often.
    private var numberMenu: some View {
        Menu {
            Button(row.values.isWarmup ? "Make Working Set" : "Make Warm-up", systemImage: "flame") { change { $0.isWarmup.toggle() } }
            Picker("Side", selection: Binding(get: { row.values.side ?? "" }, set: { side in change { $0.side = side.isEmpty ? nil : side } })) {
                Text("Both sides").tag(""); Text("Left").tag("L"); Text("Right").tag("R")
            }
            if !row.isNew { Button("Set Details", systemImage: "slider.horizontal.3", action: onDetails) }
            Button("Delete Set", systemImage: "trash", role: .destructive, action: onDelete)
        } label: {
            Text((row.values.isWarmup ? "W" : "\(index + 1)") + (row.values.side ?? ""))
                .font(PGFont.display(16)).minimumScaleFactor(0.7).lineLimit(1)
                .foregroundStyle(row.values.isWarmup ? PGColor.warning : PGColor.ink)
                .frame(width: SetColumns.number, height: 32)
                .background(PGColor.surfaceRaised, in: Circle())
                .frame(minHeight: PGMetrics.minTouchTarget)
        }
        .accessibilityLabel("\(row.values.isWarmup ? "Warm-up set" : "Set") \(index + 1), options")
    }

    @ViewBuilder private var previousButton: some View {
        if let previous, let text = editor.rules.previousText(previous) {
            Button {
                editor.forget(rowId: row.id)
                Task { await sets.fillFromPrevious(row, index: index) }
            } label: {
                Text(text).font(PGFont.text(13, .medium)).foregroundStyle(accent.text).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: PGMetrics.minTouchTarget).contentShape(Rectangle())
            }
            .accessibilityLabel("Previous \(text)").accessibilityHint("Uses these numbers for this set")
        } else {
            Text("–").font(PGFont.caption()).foregroundStyle(PGColor.muted).frame(maxWidth: .infinity)
                .accessibilityLabel("No previous set")
        }
    }

    private func field(_ kind: SetFieldKind, width: CGFloat, label: String, placeholder: String) -> some View {
        let field = SetFieldEditor.Field(rowId: row.id, kind: kind)
        let isFocused = focus.wrappedValue == field, isWrong = editor.errors[field] != nil
        return TextField(placeholder, text: Binding(get: { editor.text(field, row: row) }, set: { editor.type($0, in: field) }))
            .keyboardType(kind == .reps ? .numberPad : .decimalPad)
            .multilineTextAlignment(.center).font(PGFont.display(17)).foregroundStyle(PGColor.ink)
            .focused(focus, equals: field)
            .frame(width: width, height: 40)
            .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.chip, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: PGRadius.chip, style: .continuous)
                    .strokeBorder(isWrong ? PGColor.danger : accent.text, lineWidth: isFocused || isWrong ? 2 : 0)
            }
            .accessibilityLabel("\(label), set \(index + 1)")
    }

    @ViewBuilder private var stateButton: some View {
        Group {
            switch row.state {
            case .saved:
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(PGColor.success).accessibilityLabel("Logged")
            case .saving:
                ProgressView().controlSize(.small)
            case .new:
                Button(action: log) { icon("checkmark.circle", accent.text) }.accessibilityLabel("Log set \(index + 1)")
            case .failed:
                Button(action: log) { icon("arrow.clockwise.circle.fill", PGColor.danger) }.accessibilityLabel("Try saving set \(index + 1) again")
            }
        }
        .frame(width: SetColumns.state)
    }

    private func icon(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 24)).foregroundStyle(color)
            .frame(width: SetColumns.state, height: PGMetrics.minTouchTarget).contentShape(Rectangle())
    }

    private var note: (text: String, color: Color)? {
        if let error = editor.error(for: row.id) { return (error, PGColor.danger) }
        if row.state == .failed { return ("Not saved. It is kept on this phone; tap to try again.", PGColor.danger) }
        if row.state == .new { return (row.values.canBeLogged ? "Not logged yet" : "Enter reps to log this set", PGColor.muted) }
        guard row.baseKg > 0 else { return nil }
        let added = row.values.weightKg ?? 0
        return ("Base \(weight(row.baseKg)) + added \(weight(added)) = \(weight(row.baseKg + added))", PGColor.muted)
    }

    private func weight(_ kg: Double) -> String { "\(editor.rules.format(editor.rules.display(kg: kg))) \(editor.rules.weightUnit)" }

    /// Leaving the fields saves what was typed; a set that only had to be confirmed is logged here.
    private func log() {
        if focus.wrappedValue?.rowId == row.id { focus.wrappedValue = nil; return }
        guard editor.error(for: row.id) == nil else { return }
        Task { await sets.save(row.id) }
    }

    private func change(_ edit: (inout SetValues) -> Void) {
        var values = row.values
        edit(&values)
        if row.isNew { sets.stage(values, to: row) } else { Task { await sets.commit(values, to: row) } }
    }
}

/// Saves what is typed: shortly after typing in a logged set, and when leaving the row for a new one.
struct SetEntrySaving: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let workoutId: String
    let sets: SetEntryStore
    @ObservedObject var editor: SetFieldEditor
    let focus: FocusState<SetFieldEditor.Field?>.Binding
    @State private var current: SetFieldEditor.Field?

    func body(content: Content) -> some View {
        content
            .onChange(of: focus.wrappedValue) { next in
                if let current { leave(current, for: next) }
                current = next
            }
            // Typing replaces the number that was filled in.
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                guard let field = note.object as? UITextField else { return }
                DispatchQueue.main.async { if focus.wrappedValue != nil { field.selectAll(nil) } }
            }
            .onChange(of: scenePhase) { if $0 != .active, let current { leave(current, for: nil) } }
            .onDisappear { if let current { leave(current, for: nil) } }
            .task(id: current.flatMap { editor.texts[$0] }) {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, let current, let row = sets.row(current.rowId, in: workoutId),
                      let values = editor.take(current, row: row, stillTyping: true) else { return }
                // Its own task: typing on must not cancel a save that is under way.
                if row.isNew { sets.stage(values, to: row) } else { Task { await sets.commit(values, to: row) } }
            }
    }

    private func leave(_ field: SetFieldEditor.Field, for next: SetFieldEditor.Field?) {
        guard let row = sets.row(field.rowId, in: workoutId) else { return }
        let values = editor.take(field, row: row)
        guard row.isNew else {
            if let values { Task { await sets.commit(values, to: row) } }
            return
        }
        if let values { sets.stage(values, to: row) }
        guard next?.rowId != field.rowId, editor.error(for: field.rowId) == nil else { return }
        Task { await sets.save(field.rowId) }
    }
}

/// The bar above the keyboard: step down or up, go to the next field, or close.
struct SetKeyboardBar: View {
    @Environment(\.pgAccent) private var accent
    let workout: ProgressaWorkout
    @ObservedObject var sets: SetEntryStore
    @ObservedObject var editor: SetFieldEditor
    let focus: FocusState<SetFieldEditor.Field?>.Binding

    var body: some View {
        if let field = focus.wrappedValue {
            HStack(spacing: PGSpacing.sm) {
                Button { step(field, -1) } label: { Image(systemName: "minus") }.buttonStyle(.pgRound).accessibilityLabel("Less")
                Button { step(field, 1) } label: { Image(systemName: "plus") }.buttonStyle(.pgRound).accessibilityLabel("More")
                Text(title(field.kind)).font(PGFont.captionBold()).foregroundStyle(PGColor.muted).lineLimit(1).frame(maxWidth: .infinity)
                if let next = editor.next(after: field, in: allRows) {
                    Button(next.kind == .weight ? "Next set" : "Next") { focus.wrappedValue = next }.buttonStyle(.pgSecondary)
                }
                Button("Done") { focus.wrappedValue = nil }.buttonStyle(PGSecondaryButtonStyle(tint: accent.text))
            }
            .padding(.horizontal, PGSpacing.md).padding(.vertical, PGSpacing.sm)
            .background(PGColor.surface)
            .overlay(alignment: .top) { PGColor.line.frame(height: 1) }
        }
    }

    private var allRows: [SetRow] { workout.exercises.flatMap { sets.rows(for: $0, in: workout.id) } }

    private func title(_ kind: SetFieldKind) -> String {
        switch kind {
        case .weight: return "Weight"
        case .reps: return "Reps"
        case .rir: return "RIR"
        }
    }

    private func step(_ field: SetFieldEditor.Field, _ direction: Double) {
        guard let row = sets.row(field.rowId, in: workout.id) else { return }
        editor.step(field, row: row, by: direction)
    }
}
