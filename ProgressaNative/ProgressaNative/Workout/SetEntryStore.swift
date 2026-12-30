import Foundation

/// Where logged sets go. `ProgressaModel` is the one on the iPhone.
@MainActor
protocol WorkoutSetWriting: AnyObject {
    func workout(id: String) -> ProgressaWorkout?
    /// Logs a new set under an id made on the phone, so a retry can never log it twice.
    func logSet(_ values: SetValues, id: String, workoutId: String, blockId: String) async -> Bool
    func updateSet(_ input: ProgressaSetInput, workoutId: String, blockId: String, setId: String) async -> Bool
    func deleteSet(workoutId: String, blockId: String, setId: String) async
    func previousSets(exerciseId: String, before workout: ProgressaWorkout) async -> [ProgressaSetInput]?
}

/// One row of the set table: a saved set, or one that still has to be logged.
struct SetRow: Identifiable, Equatable {
    enum State: Equatable { case saved, new, saving, failed }

    let id: String
    let workoutId: String
    let blockId: String
    var values: SetValues
    var baseKg: Double
    var state: State
    /// Not on the server yet.
    var isNew: Bool
}

/// Everything entered during a workout that the server does not have yet. It is kept on the phone
/// until it is saved, so leaving the screen, losing the connection or quitting the app loses nothing.
@MainActor
final class SetEntryStore: ObservableObject {
    struct Entry: Codable, Equatable {
        let id: String
        let workoutId: String
        let blockId: String
        var values: SetValues
        var createdAt: Date
        /// Logged on the Apple Watch, so it is saved without asking again.
        var fromWatch: Bool?
    }

    @Published private(set) var entries: [String: Entry] = [:] { didSet { if entries != oldValue { persist() } } }
    @Published private var saving: Set<String> = []
    @Published private var failed: Set<String> = []
    @Published private var previous: [String: [ProgressaSetInput]] = [:]
    private var removed: Set<String> = []
    private var logged: Set<String> = []

    weak var writer: (any WorkoutSetWriting)?
    /// A set of the running workout was logged; called once per set, at the moment the user did it.
    var onSetLogged: () -> Void = {}

    private let defaults: UserDefaults
    static let storageKey = "progressa.setEntries.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey), let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = saved
        }
    }

    // MARK: Reading

    func rows(for exercise: ProgressaExercise, in workoutId: String) -> [SetRow] {
        let saved = exercise.sets.filter { !removed.contains($0.id) }.map { set in
            SetRow(id: set.id, workoutId: workoutId, blockId: exercise.id, values: entries[set.id]?.values ?? SetValues(set),
                   baseKg: set.baseWeightKg ?? 0, state: state(set.id, isNew: false), isNew: false)
        }
        let known = Set(exercise.sets.map(\.id))
        let new = entries.values.filter { $0.blockId == exercise.id && $0.workoutId == workoutId && !known.contains($0.id) }
            .sorted { $0.createdAt < $1.createdAt }
            .map { SetRow(id: $0.id, workoutId: workoutId, blockId: exercise.id, values: $0.values, baseKg: 0, state: state($0.id, isNew: true), isNew: true) }
        return saved + new
    }

    func row(_ id: String, in workoutId: String) -> SetRow? {
        for exercise in writer?.workout(id: workoutId)?.exercises ?? [] {
            if let row = rows(for: exercise, in: workoutId).first(where: { $0.id == id }) { return row }
        }
        return nil
    }

    private func state(_ id: String, isNew: Bool) -> SetRow.State {
        if saving.contains(id) { return .saving }
        if failed.contains(id) { return .failed }
        return isNew ? .new : .saved
    }

    /// Sets that were entered but are not on the server.
    func unsavedCount(in workoutId: String) -> Int { entries.values.filter { $0.workoutId == workoutId }.count }

    // MARK: Last time

    func previousSets(for exercise: ProgressaExercise, in workoutId: String) -> [ProgressaSetInput] {
        previous[Self.previousKey(workoutId, exercise.exerciseId)] ?? []
    }

    func loadPrevious(for workout: ProgressaWorkout) async {
        for exerciseId in Set(workout.exercises.map(\.exerciseId)) {
            let key = Self.previousKey(workout.id, exerciseId)
            guard previous[key] == nil, let sets = await writer?.previousSets(exerciseId: exerciseId, before: workout) else { continue }
            previous[key] = sets
        }
    }

    private static func previousKey(_ workoutId: String, _ exerciseId: String) -> String { "\(workoutId)|\(exerciseId)" }

    /// Tapping "Previous" fills in that set.
    func fillFromPrevious(_ row: SetRow, index: Int) async {
        guard let exercise = writer?.workout(id: row.workoutId)?.exercises.first(where: { $0.id == row.blockId }) else { return }
        let sets = previousSets(for: exercise, in: row.workoutId)
        guard sets.indices.contains(index) else { return }
        var values = self.row(row.id, in: row.workoutId)?.values ?? row.values
        values.weightKg = sets[index].weightKg
        values.reps = sets[index].reps
        await commit(values, to: row)
    }

    // MARK: Entering

    /// Adds a row with the numbers of the set before it, or of last time. It is logged once confirmed or edited.
    @discardableResult
    func addSet(to exercise: ProgressaExercise, in workoutId: String, now: Date = .now) -> String {
        let rows = rows(for: exercise, in: workoutId)
        let lastTime = previousSets(for: exercise, in: workoutId)
        var values = SetValues()
        if let last = rows.last?.values {
            values = SetValues(weightKg: last.weightKg, reps: last.reps, side: last.side)
        } else if let first = lastTime.first {
            values = SetValues(weightKg: first.weightKg, reps: first.reps, side: first.side, isWarmup: first.isWarmup)
        }
        let id = UUID().uuidString.lowercased()
        entries[id] = Entry(id: id, workoutId: workoutId, blockId: exercise.id, values: values, createdAt: now)
        return id
    }

    /// Keeps what is typed in a set that is not logged yet, without logging it.
    func stage(_ values: SetValues, to row: SetRow) {
        guard row.isNew, var entry = entries[row.id] else { return }
        entry.values = values
        entries[row.id] = entry
    }

    /// The entered sets of a workout that can be logged.
    func logAll(in workoutId: String) async {
        for entry in entries.values.filter({ $0.workoutId == workoutId }).sorted(by: { $0.createdAt < $1.createdAt }) { await save(entry.id) }
    }

    /// Takes over new values and saves them. Edits made while a save is on its way are sent after it,
    /// as an update of the same set.
    func commit(_ values: SetValues, to row: SetRow) async {
        guard !removed.contains(row.id) else { return }
        entries[row.id] = Entry(id: row.id, workoutId: row.workoutId, blockId: row.blockId, values: values,
                                createdAt: entries[row.id]?.createdAt ?? .now, fromWatch: entries[row.id]?.fromWatch)
        await save(row.id)
    }

    /// A set logged or changed on the Apple Watch, under the id made there. The watch runs its own
    /// rest after a set, so that is not started here again.
    func receive(_ values: SetValues, id: String, workoutId: String, blockId: String, at date: Date) async {
        guard !removed.contains(id) else { return }
        logged.insert(id)
        entries[id] = Entry(id: id, workoutId: workoutId, blockId: blockId, values: values, createdAt: entries[id]?.createdAt ?? date, fromWatch: true)
        await save(id)
    }

    /// Sets from the watch that could not be saved yet, of every workout.
    func retryFromWatch() async {
        for id in entries.values.filter({ $0.fromWatch == true }).sorted(by: { $0.createdAt < $1.createdAt }).map(\.id) {
            logged.insert(id)
            await save(id)
        }
    }

    var hasWatchSets: Bool { entries.values.contains { $0.fromWatch == true } }
    func hasWatchSets(in workoutId: String) -> Bool { entries.values.contains { $0.fromWatch == true && $0.workoutId == workoutId } }

    /// The set is gone, so an edit of it has nowhere to go.
    func drop(_ id: String) { entries[id] = nil; failed.remove(id) }

    /// Entered on the phone, but not confirmed as done yet.
    func isUnconfirmed(_ row: SetRow) -> Bool { row.state == .new && entries[row.id]?.fromWatch != true }

    func save(_ id: String) async {
        guard let first = entries[id], first.values.canBeLogged, !saving.contains(id), let writer else { return }
        if writer.workout(id: first.workoutId)?.isInProgress == true, logged.insert(id).inserted { onSetLogged() }
        saving.insert(id)
        defer { saving.remove(id) }
        failed.remove(id)
        while let entry = entries[id], entry.values.canBeLogged {
            let existing = writer.workout(id: entry.workoutId)?.exercises.first { $0.id == entry.blockId }?.sets.first { $0.id == id }
            let success: Bool
            if let existing {
                success = SetValues(existing) == entry.values ? true : await writer.updateSet(
                    entry.values.input(baseKg: existing.baseWeightKg ?? 0), workoutId: entry.workoutId, blockId: entry.blockId, setId: id
                )
            } else {
                success = await writer.logSet(entry.values, id: id, workoutId: entry.workoutId, blockId: entry.blockId)
            }
            // Removed during the save: take it off the server too.
            if removed.contains(id) {
                if success { await writer.deleteSet(workoutId: entry.workoutId, blockId: entry.blockId, setId: id) }
                return
            }
            guard success else { failed.insert(id); return }
            if entries[id]?.values == entry.values { entries[id] = nil }
        }
    }

    func remove(_ row: SetRow) async {
        let isSaving = saving.contains(row.id)
        entries[row.id] = nil
        failed.remove(row.id)
        if isSaving { removed.insert(row.id); return }
        guard !row.isNew else { return }
        await writer?.deleteSet(workoutId: row.workoutId, blockId: row.blockId, setId: row.id)
    }

    /// Tries again what could not be saved, for example when the app comes back or the workout is finished.
    func retry(in workoutId: String) async {
        for id in entries.values.filter({ $0.workoutId == workoutId && failed.contains($0.id) }).sorted(by: { $0.createdAt < $1.createdAt }).map(\.id) {
            logged.insert(id)
            await save(id)
        }
    }

    /// After a restart nothing is marked as failed yet, while edits of saved sets were meant to be saved.
    func resumeAfterLaunch(in workout: ProgressaWorkout) async {
        let saved = Set(workout.exercises.flatMap(\.sets).map(\.id))
        for id in entries.values.filter({ $0.workoutId == workout.id && saved.contains($0.id) }).map(\.id) {
            logged.insert(id)
            await save(id)
        }
    }

    /// The workout is over or gone. Its previous sets stay: its screen may still be open.
    func forget(workoutId: String, keepingWatchSets: Bool = false) {
        entries = entries.filter { $0.value.workoutId != workoutId || (keepingWatchSets && $0.value.fromWatch == true) }
    }

    func forgetEverything() {
        entries = [:]; previous = [:]; failed = []; removed = []; logged = []
    }

    private func persist() {
        if entries.isEmpty { defaults.removeObject(forKey: Self.storageKey) }
        else if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// The text being typed in the set table. Separate from the values, so a half-typed "72." stays as it is.
@MainActor
final class SetFieldEditor: ObservableObject {
    struct Field: Hashable { let rowId: String; let kind: SetFieldKind }

    @Published private(set) var texts: [Field: String] = [:]
    @Published private(set) var errors: [Field: String] = [:]
    var rules = SetFieldRules()

    func text(_ field: Field, row: SetRow) -> String { texts[field] ?? rules.text(field.kind, of: row.values) }

    func type(_ text: String, in field: Field) {
        guard texts[field] != text else { return }
        texts[field] = text
        errors[field] = nil
    }

    func error(for rowId: String) -> String? {
        SetFieldKind.allCases.lazy.compactMap { self.errors[Field(rowId: rowId, kind: $0)] }.first
    }

    /// The values to save when the field is left, or nil when nothing changed or the input is wrong.
    /// While the user is still typing (`stillTyping`) the text stays and mistakes are not reported yet.
    func take(_ field: Field, row: SetRow, stillTyping: Bool = false) -> SetValues? {
        guard let text = texts[field] else { return nil }
        // Unchanged text is never written back: 60 kg shown in pounds would come back rounded.
        guard text != rules.text(field.kind, of: row.values) else {
            if !stillTyping { texts[field] = nil; errors[field] = nil }
            return nil
        }
        switch rules.validate(text, field.kind) {
        case .invalid(let message):
            if !stillTyping { errors[field] = message }
            return nil
        case .value(let value):
            if !stillTyping { texts[field] = nil; errors[field] = nil }
            return rules.applying(value, to: field.kind, in: row.values)
        }
    }

    func step(_ field: Field, row: SetRow, by direction: Double) {
        type(rules.stepped(text(field, row: row), field.kind, by: direction), in: field)
    }

    /// Weight → reps → RIR → the weight of the next set; nil after the last one.
    func next(after field: Field, in rows: [SetRow]) -> Field? {
        switch field.kind {
        case .weight: return Field(rowId: field.rowId, kind: .reps)
        case .reps: return Field(rowId: field.rowId, kind: .rir)
        case .rir:
            guard let index = rows.firstIndex(where: { $0.id == field.rowId }), rows.indices.contains(index + 1) else { return nil }
            return Field(rowId: rows[index + 1].id, kind: .weight)
        }
    }

    func forget(rowId: String) {
        texts = texts.filter { $0.key.rowId != rowId }
        errors = errors.filter { $0.key.rowId != rowId }
    }
}
