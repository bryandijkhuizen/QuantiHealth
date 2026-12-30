import Combine
import HealthKit
import UIKit

/// The phone's side of the Apple Watch app. It tells the watch what is going on, and carries out what
/// the user did there: every event once, in the order it happened. Without a watch it does nothing.
@MainActor
final class PhoneWatchLink: ObservableObject {
    private struct Saved: Codable {
        var inbox: [WatchEvent] = []
        var handled: [UUID] = []
        var settings = WatchSettings()
        var restChangedAt = Date.distantPast
        var ended: [EndedWorkout] = []
        var recordingsToDelete: [UUID] = []
        var planned: [WatchPlannedSession] = []
        /// Workouts the watch is recording and has not reported yet.
        var onWatch: [String] = []
        /// What the watch recorded along with an outdoor workout of the phone.
        var results: [WatchRecordingResult] = []
        /// Outdoor workouts recorded on the phone, and those it saved in Apple Health itself.
        var phoneOutdoors: [String] = []
        var savedByPhone: [String] = []
        /// Started on the watch, or the watch was woken for it already.
        var knownToWatch: [String] = []
        var lastWorkout: WatchActiveWorkout?
    }

    /// Progressa is on a paired Apple Watch.
    @Published private(set) var isInstalled = false
    /// What the watch measures now.
    @Published private(set) var live: WatchLive?

    let heartRate = WatchHeartRateSource()
    private let transport: any WatchTransport
    private let storage: WatchLinkStorage
    private let now: () -> Date
    private let wakeWatch: (WatchActivity) -> Void
    private let recordingWait: TimeInterval
    private weak var model: ProgressaModel?
    private weak var workouts: LiveWorkoutModel?
    private var saved: Saved
    private var published: PhoneState?
    private var subscriptions: Set<AnyCancellable> = []
    private var updating: Task<Void, Never>?
    private var processing: Task<Void, Never>?
    private var processesAgain = false
    private var plansKey: [String: PlannedTraining]?
    private var plansReadAt = Date.distantPast
    private var previousKey: [String]?

    static let storageKey = "progressa.watch.link"
    static let startWindow: TimeInterval = 120

    init(transport: any WatchTransport, defaults: UserDefaults = .standard, recordingWait: TimeInterval = 20,
         now: @escaping () -> Date = { Date() }, wakeWatch: @escaping (WatchActivity) -> Void = PhoneWatchLink.startWatchApp) {
        self.transport = transport
        self.now = now
        self.wakeWatch = wakeWatch
        self.recordingWait = recordingWait
        storage = WatchLinkStorage(defaults: defaults)
        saved = storage.read(Self.storageKey) ?? Saved()
    }

    nonisolated static func startWatchApp(_ activity: WatchActivity) {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity.hkType
        configuration.locationType = activity == .strength ? .indoor : .outdoor
        HKHealthStore().startWatchApp(with: configuration) { _, _ in }
    }

    func attach(to workouts: LiveWorkoutModel, model: ProgressaModel) {
        self.workouts = workouts
        self.model = model
        // The rest settings of the phone are where the watch starts.
        if saved.settings.changedAt == .distantPast {
            saved.settings.rest = workouts.rest.settings
            saved.settings.changedAt = Date(timeIntervalSince1970: 1)
        }
        workouts.rest.onChange = { [weak self] _ in
            guard let self else { return }
            self.saved.restChangedAt = self.now()
            self.changed()
        }
        workouts.health.isOnWatch = { [weak self] in self?.saved.onWatch.contains($0) == true }
        transport.onPacket = { [weak self] packet, reply in self?.receive(packet, reply: reply) }
        transport.onChange = { [weak self] in self?.connectionChanged() }
        let changes: [AnyPublisher<Void, Never>] = [
            workouts.rest.$settings.map { _ in }.eraseToAnyPublisher(), workouts.sets.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            workouts.outdoor.$phase.map { _ in }.eraseToAnyPublisher(), workouts.health.$isEnabled.map { _ in }.eraseToAnyPublisher(),
            model.$session.map { _ in }.eraseToAnyPublisher(), model.$profile.map { _ in }.eraseToAnyPublisher(),
            model.$workoutSyncState.map { _ in }.eraseToAnyPublisher(), model.plans.$stored.map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes).sink { [weak self] in self?.changed() }.store(in: &subscriptions)
        isInstalled = transport.isCounterpartInstalled
    }

    // MARK: Settings

    var settings: WatchSettings { saved.settings }

    func change(_ change: (inout WatchSettings) -> Void) {
        var new = saved.settings
        change(&new)
        guard new != saved.settings else { return }
        new.changedAt = now()
        objectWillChange.send()
        saved.settings = new
        workouts?.rest.settings = new.rest
        changed()
    }

    /// The watch measures this moment and taps the wrist itself, so the phone does not have to.
    var watchAlertsRest: Bool { live?.isCurrent(at: now()) == true }

    var usesPoundsOnWatch: Bool { settings.weightUnit == .profile ? model?.measurementUnitSystem == .imperial : settings.weightUnit == .lb }

    /// An outdoor workout started on the watch, which the phone does not record itself.
    var outdoorOnWatch: WatchLive? { live.flatMap { $0.activity != .strength && $0.workoutId != workouts?.outdoor.id ? $0 : nil } }

    // MARK: Telling the watch

    /// Several changes at once become one message.
    func changed() {
        guard updating == nil else { return }
        updating = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard let self else { return }
            self.updating = nil
            self.update()
        }
    }

    private func connectionChanged() {
        isInstalled = transport.isCounterpartInstalled
        guard isInstalled else { return }
        changed()
        process()
    }

    private func update() {
        guard let model, let workouts, isInstalled else { return persist() }
        if workouts.rest.settings != saved.settings.rest {
            objectWillChange.send()
            saved.settings.rest = workouts.rest.settings
            saved.settings.changedAt = now()
        }
        guard let state = makeState() else { return persist() }
        persist()
        if published?.isSame(as: state) != true {
            published = state
            transport.publish(.state(state))
            if transport.isReachable { transport.send(.state(state), reply: nil) }
        }
        wakeIfNeeded(state.workout)
        loadPrevious()
        refreshPlans()
        if model.session != nil, !saved.inbox.isEmpty { process() }
    }

    private func persist() { storage.write(saved, Self.storageKey) }

    /// nil while this app does not know yet who is signed in: an empty state would stop the watch.
    private func makeState() -> PhoneState? {
        guard let model, let workouts, model.isBootstrapped else { return nil }
        let workout = currentWorkout()
        // Not the latest any more: over, or gone.
        if let last = saved.lastWorkout, last.id != workout?.id, last.id != model.activeWorkout?.id { end(last) }
        saved.lastWorkout = workout
        var state = PhoneState(sentAt: now(), userId: model.session?.userId)
        state.usesPounds = model.measurementUnitSystem == .imperial
        state.savesStrengthToHealth = workouts.health.isEnabled
        state.settings = saved.settings
        state.workout = workout
        state.rest = RestState(countdown: workouts.rest.countdown, changedAt: saved.restChangedAt)
        state.planned = model.session == nil ? [] : saved.planned
        state.recentExercises = recentExercises()
        state.ended = saved.ended
        state.recordingsToDelete = saved.recordingsToDelete
        state.handled = saved.handled.suffix(300)
        return state
    }

    private func currentWorkout() -> WatchActiveWorkout? {
        guard let model, let workouts, model.session != nil else { return nil }
        let outdoor = workouts.outdoor
        if let track = outdoor.track, outdoor.phase == .recording || outdoor.phase == .paused {
            remember(outdoor.id, in: \.phoneOutdoors)
            return WatchActiveWorkout(id: outdoor.id, activity: WatchActivity(outdoor.activity), title: outdoor.activity.rawValue,
                                      startedAt: track.startedAt, isPaused: outdoor.phase == .paused, target: outdoor.target)
        }
        guard let workout = model.activeWorkout else {
            // The workouts could not be read yet, for example because the phone is locked.
            var isKnown = !model.workouts.isEmpty
            if case .fresh = model.workoutSyncState { isKnown = true }
            return isKnown || saved.lastWorkout?.activity != .strength ? nil : saved.lastWorkout
        }
        var result = WatchActiveWorkout(id: workout.id, activity: .strength, title: workout.title, startedAt: workout.startedAt ?? workout.createdAt)
        result.exercises = workout.exercises.map { exercise in
            let rows = workouts.sets.rows(for: exercise, in: workout.id)
            result.unloggedSets += rows.filter(workouts.sets.isUnconfirmed).count
            return WatchExercise(
                id: exercise.id, exerciseId: exercise.exerciseId, name: exercise.name, muscleGroup: exercise.muscleGroup, weightType: exercise.weightType,
                sets: rows.filter { !workouts.sets.isUnconfirmed($0) }.map { WatchSet(id: $0.id, values: $0.values, baseKg: $0.baseKg) },
                previous: workouts.sets.previousSets(for: exercise, in: workout.id).map(\.values)
            )
        }
        return result
    }

    private func recentExercises() -> [WatchExercise] {
        var seen: Set<String> = [], result: [WatchExercise] = []
        for exercise in (model?.workouts ?? []).filter({ !$0.isInProgress }).prefix(40).flatMap(\.exercises) where seen.insert(exercise.exerciseId).inserted {
            result.append(WatchExercise(id: exercise.exerciseId, exerciseId: exercise.exerciseId, name: exercise.name, muscleGroup: exercise.muscleGroup,
                                        weightType: exercise.weightType, previous: exercise.sets.map(SetValues.init)))
            if result.count == 20 { break }
        }
        return result
    }

    private func end(_ workout: WatchActiveWorkout) {
        // Not finished or thrown away by anyone: this app was stopped during the workout and lost its
        // recording. The watch still has one and carries on alone.
        if workout.activity != .strength, workouts?.outdoor.id != workout.id, !saved.ended.contains(where: { $0.id == workout.id }), !saved.savedByPhone.contains(workout.id) {
            return saved.phoneOutdoors.removeAll { $0 == workout.id }
        }
        let end = workout.activity == .strength ? model?.workout(id: workout.id)?.endedAt : nil
        ended(workout.id, at: end)
    }

    private func ended(_ id: String, at end: Date?) {
        guard !saved.ended.contains(where: { $0.id == id }) else { return }
        saved.ended = saved.ended.suffix(19) + [EndedWorkout(id: id, end: end)]
        if live?.workoutId == id { live = nil }
    }

    private func remember(_ id: String, in list: WritableKeyPath<Saved, [String]>) {
        guard !saved[keyPath: list].contains(id) else { return }
        saved[keyPath: list] = saved[keyPath: list].suffix(19) + [id]
    }

    private func wakeIfNeeded(_ workout: WatchActiveWorkout?) {
        guard let workout, saved.settings.recordsWithWatch, !saved.knownToWatch.contains(workout.id) else { return }
        remember(workout.id, in: \.knownToWatch)
        persist()
        if now().timeIntervalSince(workout.startedAt) < Self.startWindow { wakeWatch(workout.activity) }
    }

    private func loadPrevious() {
        guard let workout = model?.activeWorkout, let sets = workouts?.sets else { return }
        let key = [workout.id] + workout.exercises.map(\.exerciseId)
        guard key != previousKey else { return }
        previousKey = key
        Task { await sets.loadPrevious(for: workout) }
    }

    // MARK: The plan

    private func refreshPlans() {
        guard let model, model.session != nil else { return }
        let library = model.plans.library, today = Calendar.current.startOfDay(for: now())
        let days = (0..<3).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
        let sessions = days.flatMap { library.sessions(on: $0) }
        let trainings = Dictionary(sessions.map { ($0.id, library.training(for: $0)) }, uniquingKeysWith: { first, _ in first })
        guard trainings != plansKey || now().timeIntervalSince(plansReadAt) > 6 * 3_600 else { return }
        plansKey = trainings
        plansReadAt = now()
        Task {
            var result: [WatchPlannedSession] = []
            for session in sessions {
                guard let training = trainings[session.id] else { continue }
                result.append(await planned(session, training))
            }
            guard plansKey == trainings else { return }
            saved.planned = result
            changed()
        }
    }

    private func planned(_ session: ScheduledSession, _ training: PlannedTraining) async -> WatchPlannedSession {
        let isStrength = !training.kind.isEndurance && (training.kind == .strength || !training.exercises.isEmpty)
        var result = WatchPlannedSession(id: session.id, date: session.date, title: training.title, subtitle: training.subtitle,
                                         activity: isStrength ? .strength : training.kind == .cycling ? .ride : .run)
        guard isStrength else {
            result.isIndoor = training.runTarget?.indoor == true
            result.target = training.runTarget.map { ([$0.shortSummary] + $0.targetLabels).filter { !$0.isEmpty }.joined(separator: " · ") }
            return result
        }
        guard let model, let matches = try? await model.matchExercises(training.exercises.map(\.exerciseName)) else {
            // No connection: what was found earlier for this session still counts.
            plansReadAt = .distantPast
            if let earlier = saved.planned.first(where: { $0.id == session.id && $0.title == training.title }) { return earlier }
            result.needsPhone = true
            return result
        }
        for planned in training.exercises {
            guard let exercise = matches[planned.exerciseName] else { result.needsPhone = true; continue }
            let previous = await model.previousSetStructure(exerciseId: exercise.id)
            var item = WatchExercise(id: planned.id, exerciseId: exercise.id, name: exercise.name, muscleGroup: exercise.muscleGroup, weightType: exercise.weightType)
            item.previous = previous.map(\.values)
            item.sets = PlannedWorkout.sets(for: planned, previous: previous).map { WatchSet(id: WatchLinkID.new(), values: $0.values) }
            result.exercises.append(item)
        }
        return result
    }

    // MARK: Hearing from the watch

    private func receive(_ packet: WatchPacket, reply: ((WatchPacket) -> Void)?) {
        switch packet {
        case .events(let events):
            for event in events {
                if let index = saved.handled.firstIndex(of: event.id) {
                    // The watch missed the confirmation: name it again among the last ones.
                    saved.handled.append(saved.handled.remove(at: index))
                } else if !saved.inbox.contains(where: { $0.id == event.id }) {
                    saved.inbox.append(event)
                }
            }
            persist() // before the answer: from here on they are safe on the phone
            process()
        case .rest(let state):
            guard state.changedAt > saved.restChangedAt else { break }
            saved.restChangedAt = state.changedAt
            workouts?.rest.adopt(state.countdown)
            changed()
        case .live(let live): receive(live)
        case .hello:
            process()
            changed()
        case .state: break
        }
        guard let reply else { return }
        reply(makeState().map { .state($0) } ?? .hello)
        persist()
    }

    private func receive(_ live: WatchLive) {
        let isOver = saved.ended.contains { $0.id == live.workoutId } || saved.results.contains { $0.workoutId == live.workoutId }
        guard !isOver else { published = nil; return changed() } // it missed that
        self.live = live
        remember(live.workoutId, in: \.onWatch)
        if let bpm = live.heartRate, let date = live.heartRateDate { heartRate.receive(bpm, at: date) }
    }

    // MARK: Carrying it out

    /// One round at a time; what arrives meanwhile gets the next one.
    func process() {
        guard !saved.inbox.isEmpty || workouts?.sets.hasWatchSets == true else { return }
        guard processing == nil else { processesAgain = true; return }
        let background = UIApplication.shared.beginBackgroundTask(withName: "Apple Watch")
        processing = Task {
            await model?.prepareForWatch()
            repeat {
                processesAgain = false
                await workouts?.sets.retryFromWatch()
                await round()
            } while processesAgain
            processing = nil
            changed()
            // The answer has to leave before iOS suspends the app again.
            try? await Task.sleep(for: .milliseconds(500))
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    /// Tests wait for this.
    func settle() async { while let processing { await processing.value } }

    private func round() async {
        var waiting: Set<String> = []
        let events = saved.inbox.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
        for event in events {
            // The next steps of a workout need the one before.
            guard event.userId == model?.session?.userId, !waiting.contains(event.workoutId) else { continue }
            guard await carryOut(event) else { waiting.insert(event.workoutId); continue }
            saved.inbox.removeAll { $0.id == event.id }
            saved.handled = saved.handled.suffix(999) + [event.id]
            persist()
            changed()
        }
    }

    /// False when it has to wait, for example for a connection.
    private func carryOut(_ event: WatchEvent) async -> Bool {
        guard let model, let workouts else { return false }
        let id = event.workoutId
        switch event.action {
        case .settings(let new):
            guard new.changedAt > saved.settings.changedAt else { return true }
            objectWillChange.send()
            saved.settings = new
            workouts.rest.settings = new.rest
            return true

        case .start(let title, let startedAt, let exercises):
            remember(id, in: \.knownToWatch)
            return await model.addWatchWorkout(id: id, title: title, startedAt: startedAt, exercises: exercises)

        case .addExercise(let exercise):
            guard let found = await find(id) else { return false }
            return found == nil ? true : await model.addWatchExercise(exercise, workoutId: id)

        case .logSet(let blockId, let setId, let values), .editSet(let blockId, let setId, let values):
            guard let found = await find(id) else { return false }
            guard let block = found?.exercises.first(where: { $0.id == blockId }) else { return true } // deleted on the phone
            if case .editSet = event.action, !workouts.sets.rows(for: block, in: id).contains(where: { $0.id == setId }) { return true }
            await workouts.sets.receive(values, id: setId, workoutId: id, blockId: blockId, at: event.date)
            return true

        case .deleteSet(let blockId, let setId):
            guard let found = await find(id) else { return false }
            guard let block = found?.exercises.first(where: { $0.id == blockId }),
                  let row = workouts.sets.rows(for: block, in: id).first(where: { $0.id == setId }) else { return true }
            if row.isNew { await workouts.sets.remove(row); return true }
            guard await model.deleteSet(workoutId: id, blockId: blockId, setId: setId, quietly: true) else { return false }
            workouts.sets.drop(setId)
            return true

        case .pause(let isPaused):
            if workouts.outdoor.id == id { if isPaused { workouts.outdoor.pause() } else { workouts.outdoor.resume() } }
            return true

        case .finish(let end, let isRecorded):
            if isRecorded, !saved.results.contains(where: { $0.workoutId == id }), !hasResult(id) { remember(id, in: \.onWatch) }
            if saved.phoneOutdoors.contains(id) {
                guard workouts.outdoor.id == id, workouts.outdoor.isActive else { return true }
                await workouts.finishOutdoor(at: end)
                return true // a problem is shown on the phone, which still has the recording
            }
            guard let found = await find(id) else { return false }
            guard let workout = found, workout.isInProgress else { return true }
            guard !workouts.sets.hasWatchSets(in: id) else { return false }
            return await workouts.finish(id, at: max(workout.startedAt ?? end, min(end, now()))) == nil

        case .recorded(let result): return await take(result)
        }
    }

    /// The recording of this workout is waiting in the inbox: it is done already.
    private func hasResult(_ id: String) -> Bool {
        saved.inbox.contains { if case .recorded = $0.action { return $0.workoutId == id } else { return false } }
    }

    /// nil: unknown because there is no connection. A nil inside: the workout does not exist any more.
    private func find(_ id: String) async -> ProgressaWorkout?? {
        guard let model else { return nil }
        if let workout = model.workout(id: id) { return .some(workout) }
        guard await model.reloadForWatch(id: id) else { return nil }
        return .some(model.workout(id: id))
    }

    private func take(_ result: WatchRecordingResult) async -> Bool {
        guard let model, let workouts else { return false }
        let id = result.workoutId
        if live?.workoutId == id { live = nil }
        if result.activity == .strength {
            saved.onWatch.removeAll { $0 == id }
            await workouts.health.watchRecorded(result, for: model.workout(id: id))
            return true
        }
        if saved.phoneOutdoors.contains(id) {
            saved.onWatch.removeAll { $0 == id }
            if let uuid = result.healthUUID, saved.savedByPhone.contains(id) { remove(uuid) } else { saved.results = saved.results.suffix(9) + [result] }
            return true
        }
        // Recorded on the watch alone. The workout id stands in when Apple Health did not take it.
        guard let health = ProgressaHealthSession(result) ?? ProgressaHealthSession(result, uuid: UUID(uuidString: id)) else { return true }
        if model.workout(id: id) == nil {
            guard await model.importHealthSession(health, id: id, quietly: true) != nil else { return false }
        }
        saved.onWatch.removeAll { $0 == id }
        return true
    }

    private func remove(_ recording: UUID) {
        saved.recordingsToDelete = saved.recordingsToDelete.filter { $0 != recording }.suffix(19) + [recording]
    }

    // MARK: An outdoor workout of the phone with the watch along

    /// The watch's recording when it covers the workout: it has the heart rate, and then the phone
    /// writes nothing. nil when the phone has to save its own.
    func recordingOnWatch(of recording: OutdoorRecording, id: String) async -> ProgressaHealthSession? {
        guard saved.onWatch.contains(id) || saved.results.contains(where: { $0.workoutId == id }) else { return nil }
        ended(id, at: recording.end)
        update()
        let deadline = Date().addingTimeInterval(recordingWait)
        while !saved.results.contains(where: { $0.workoutId == id }), transport.isReachable, Date() < deadline {
            takeWaitingResult(id)
            try? await Task.sleep(for: .milliseconds(100))
        }
        takeWaitingResult(id)
        guard let result = saved.results.first(where: { $0.workoutId == id }), result.activeSeconds >= recording.activeSeconds * 0.9 else { return nil }
        var health = ProgressaHealthSession(result)
        if health?.distanceMeters == nil { health?.distanceMeters = recording.track.distanceMeters }
        return health
    }

    /// The finish itself can come from the inbox. The result after it would then wait for its turn.
    private func takeWaitingResult(_ id: String) {
        for event in saved.inbox where event.workoutId == id {
            if case .recorded(let result) = event.action, !saved.results.contains(where: { $0.workoutId == id }) { saved.results.append(result) }
        }
    }

    /// The phone saved the workout in Apple Health itself, so a recording of the watch has to go.
    func savedByPhone(_ id: String) {
        remember(id, in: \.savedByPhone)
        saved.results.filter { $0.workoutId == id }.compactMap(\.healthUUID).forEach(remove)
        changed()
    }

    /// Thrown away on the phone, also after the watch had saved its part.
    func discarded(_ id: String) {
        guard saved.phoneOutdoors.contains(id) else { return }
        ended(id, at: nil)
        savedByPhone(id)
    }

    // MARK: What the phone reports

    func strengthEnded(_ id: String, at end: Date?) {
        ended(id, at: end)
        changed()
    }

    /// In progress again after it was finished.
    func strengthReopened(_ id: String) { saved.ended.removeAll { $0.id == id } }

    func signedOut() {
        saved.planned = []; saved.lastWorkout = nil; saved.onWatch = []; saved.results = []
        plansKey = nil; live = nil
        changed()
    }
}

extension ProgressaSetInput {
    var values: SetValues { SetValues(weightKg: weightKg, reps: reps, rir: rir, side: side, isWarmup: isWarmup) }
}

extension ProgressaHealthSession {
    init?(_ result: WatchRecordingResult) { self.init(result, uuid: result.healthUUID) }

    init?(_ result: WatchRecordingResult, uuid: UUID?) {
        guard let uuid else { return nil }
        self.init(workoutUUID: uuid, start: result.start, end: result.end, activityType: ProgressaHealthKitService.activityName(result.activity.hkType),
                  calories: result.energyKcal, distanceMeters: result.distanceMeters, activeSeconds: Int(result.activeSeconds),
                  averageHeartRate: result.averageHeartRate, maxHeartRate: result.maxHeartRate)
    }
}

/// Heart rate straight from the watch, seconds old instead of the minutes Apple Health can take.
@MainActor
final class WatchHeartRateSource: HeartRateSource {
    private var onReading: ((Double, Date) -> Void)?
    func start(since: Date, onReading: @escaping @MainActor (Double, Date) -> Void) { self.onReading = onReading }
    func stop() { onReading = nil }
    func receive(_ bpm: Double, at date: Date) { onReading?(bpm, date) }
}

/// Several sources at once; the newest reading is shown.
@MainActor
final class CombinedHeartRateSource: HeartRateSource {
    private let sources: [any HeartRateSource]
    init(_ sources: [any HeartRateSource]) { self.sources = sources }
    func start(since: Date, onReading: @escaping @MainActor (Double, Date) -> Void) { sources.forEach { $0.start(since: since, onReading: onReading) } }
    func stop() { sources.forEach { $0.stop() } }
}
