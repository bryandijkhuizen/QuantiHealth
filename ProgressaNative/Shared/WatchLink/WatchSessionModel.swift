import Foundation

/// The watch's side of a workout. It shows what the phone knows with everything on top that the phone
/// has not confirmed yet, so the watch works the same with and without the phone.
@MainActor
final class WatchSessionModel: ObservableObject {
    struct Summary: Equatable, Identifiable {
        let id: String
        var title: String
        var seconds: TimeInterval
        var setCount = 0
        var volumeKg: Double = 0
        var result: WatchRecordingResult?
        var isSaving = true
    }

    private struct Saved: Codable {
        var phone = PhoneState()
        var settings = WatchSettings()
        var restChangedAt = Date.distantPast
        var outbox: [WatchEvent] = []
        /// Handed to the system for delivery; not handed over a second time.
        var queued: Set<UUID> = []
        var recording: WatchRecordingRequest?
    }

    @Published private(set) var workout: WatchActiveWorkout?
    @Published private(set) var recording: WatchRecordingRequest?
    @Published private(set) var live: WatchLive?
    @Published private(set) var isReachable = false
    @Published private(set) var isStarting = false
    /// The phone is being asked whether a workout is going on there.
    @Published private(set) var isAskingPhone = false
    @Published var summary: Summary?
    @Published var message: String?
    let rest: RestTimer

    private var saved: Saved
    private let transport: any WatchTransport
    private let recorder: any WatchRecording
    private let storage: WatchLinkStorage
    private let now: () -> Date
    private let askTimeout: TimeInterval
    private var isSending = false
    private var isStopping = false
    private var isReady = false
    private var phoneAskedAt: Date?
    private var liveSentAt = Date.distantPast
    private var heartRateSentDate: Date?
    private var deleted: Set<UUID> = []

    static let storageKey = "progressa.watch.session"
    static let liveInterval: TimeInterval = 3
    /// The phone starts the watch only right after its own start, so an older workout is not what it meant.
    static let startWindow: TimeInterval = 300

    init(transport: any WatchTransport, recorder: any WatchRecording, alerts: any RestAlerting,
         defaults: UserDefaults = .standard, askTimeout: TimeInterval = 2, now: @escaping () -> Date = { Date() }) {
        self.transport = transport
        self.askTimeout = askTimeout
        self.recorder = recorder
        self.now = now
        storage = WatchLinkStorage(defaults: defaults)
        saved = storage.read(Self.storageKey) ?? Saved()
        rest = RestTimer(defaults: defaults, alerts: alerts, now: now)
        recording = saved.recording
        rest.onChange = { [weak self] in self?.restChanged($0) }
        transport.onPacket = { [weak self] packet, reply in self?.receive(packet); reply?(.hello) }
        transport.onChange = { [weak self] in self?.connectionChanged() }
        recorder.onLive = { [weak self] in self?.measured() }
        recorder.onEnded = { [weak self] in self?.recordingStopped($0) }
        rest.settings = saved.settings.rest
        refresh()
    }

    // MARK: Reading

    var phone: PhoneState { saved.phone }
    var settings: WatchSettings { saved.settings }
    var isSignedIn: Bool { phone.userId != nil }
    var pendingCount: Int { outbox.count }
    var usesPounds: Bool { settings.weightUnit == .profile ? phone.usesPounds : settings.weightUnit == .lb }
    /// Without the phone nobody else can log a set, so then the watch can, whatever the setting says.
    var hasControls: Bool { settings.watchHasControls || !isReachable }
    var isRecordingWorkout: Bool { recording != nil && recording?.workoutId == workout?.id }

    /// Today's strength sessions from the plan that are still to do.
    var plannedToday: [WatchPlannedSession] {
        phone.planned.filter { $0.activity == .strength && Calendar.current.isDate($0.date, inSameDayAs: now()) }
    }

    private var outbox: [WatchEvent] { saved.outbox.filter { $0.userId == phone.userId } }

    /// The phone's workout with everything it has not confirmed yet.
    private func merged() -> WatchActiveWorkout? {
        // An iPhone with version 2.9.0 can be recording a run or ride itself; the watch stays out of that.
        let phoneWorkout = phone.workout?.activity == .strength ? phone.workout : nil
        var current = phoneWorkout
        for event in outbox {
            if case .start(let title, let startedAt, let exercises) = event.action, phoneWorkout?.id != event.workoutId {
                current = WatchActiveWorkout(id: event.workoutId, activity: .strength, title: title, startedAt: startedAt, exercises: exercises)
            }
            guard current?.id == event.workoutId else { continue }
            switch event.action {
            case .start(_, _, let exercises):
                // The phone may have only a part of it yet.
                for exercise in exercises where current?.exercises.contains(where: { $0.id == exercise.id }) == false { current?.exercises.append(exercise) }
            case .addExercise(let exercise):
                if current?.exercises.contains(where: { $0.id == exercise.id }) == false { current?.exercises.append(exercise) }
            case .logSet(let blockId, let setId, let values), .editSet(let blockId, let setId, let values):
                guard let block = current?.exercises.firstIndex(where: { $0.id == blockId }) else { continue }
                if let index = current?.exercises[block].sets.firstIndex(where: { $0.id == setId }) {
                    current?.exercises[block].sets[index].values = values
                } else {
                    current?.exercises[block].sets.append(WatchSet(id: setId, values: values))
                }
            case .deleteSet(let blockId, let setId):
                guard let block = current?.exercises.firstIndex(where: { $0.id == blockId }) else { continue }
                current?.exercises[block].sets.removeAll { $0.id == setId }
            case .finish: current = phoneWorkout?.id == event.workoutId ? nil : phoneWorkout
            case .pause, .recorded, .settings: break
            }
        }
        return current
    }

    private func refresh() {
        let new = merged()
        if new != workout { workout = new }
        if saved.recording != recording { recording = saved.recording }
        storage.write(saved, Self.storageKey)
        objectWillChange.send() // for what is read from `saved`
    }

    // MARK: The app

    /// Once at launch: picks up a recording that was running when the app stopped.
    func launched() async {
        if let request = saved.recording {
            if request.activity != .strength {
                await endOutdoor(request)
            } else if await recorder.recover(request) {
                if request.end != nil || request.isDiscarded { await stopRecording(at: request.end) }
            } else {
                saved.recording = nil
                // Nothing was saved here, so the phone puts the workout in Apple Health.
                add(.recorded(WatchRecordingResult(workoutId: request.workoutId, activity: request.activity, start: request.startedAt,
                                                   end: request.end ?? now(), activeSeconds: 0)), to: request.workoutId, userId: request.userId)
                refresh()
            }
        }
        isReady = true
        connectionChanged()
        await startForPhone()
    }

    /// Version 2.9.0 was recording a run or ride when this version was installed. It ends here, and what
    /// was measured goes to Apple Health.
    private func endOutdoor(_ request: WatchRecordingRequest) async {
        let name = request.activity.title.lowercased()
        guard await recorder.recover(request) else {
            saved.recording = nil
            message = "Progressa now records strength workouts only. Look in Apple Health for what was saved of your \(name)."
            return refresh()
        }
        let isSaved = await stopRecording(at: request.isDiscarded ? nil : request.end ?? now())?.healthUUID != nil
        guard !request.isDiscarded else { return }
        message = "Progressa now records strength workouts only. Your \(name) has ended\(isSaved ? " and is saved in Apple Health." : ", but Apple Health did not accept it.")"
    }

    func cameToFront() {
        rest.finishIfOver(inFront: false)
        connectionChanged()
    }

    /// The phone started a workout and woke the watch to record it.
    func launchedByPhone() async {
        phoneAskedAt = now()
        connectionChanged()
        await startForPhone()
    }

    private func startForPhone() async {
        guard isReady, let asked = phoneAskedAt else { return }
        guard now().timeIntervalSince(asked) < Self.startWindow else { phoneAskedAt = nil; return }
        // Its state can still be on its way.
        guard let workout, now().timeIntervalSince(workout.startedAt) < Self.startWindow else { return }
        phoneAskedAt = nil
        await recordHere()
    }

    // MARK: Starting

    func startStrength(title: String = "Workout", exercises: [WatchExercise] = []) async {
        guard canStart else { return }
        await askPhone()
        if let workout { message = "“\(workout.title)” is already going on. Finish it first."; return }
        guard canStart else { return }
        let id = WatchLinkID.new(), start = now()
        add(.start(title: title, startedAt: start, exercises: exercises.map { $0.copy() }), to: id)
        haptic?()
        // Starting a recording would stop the one of another app, such as Workout.
        if phone.savesStrengthToHealth { await recordHere() }
    }

    func start(_ session: WatchPlannedSession) async {
        guard session.activity == .strength else { return }
        await startStrength(title: session.title, exercises: session.exercises)
    }

    /// What the watch knows can be old: a workout can just have been started on the phone. Out of reach,
    /// or without an answer in time, the watch starts on its own.
    private func askPhone() async {
        guard transport.isReachable else { return }
        isAskingPhone = true
        defer { isAskingPhone = false }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var isDone = false
            func done() {
                guard !isDone else { return }
                isDone = true
                continuation.resume()
            }
            transport.send(.hello) { [weak self] answer in
                if let answer { self?.receive(answer) }
                done()
            }
            Task {
                try? await Task.sleep(for: .seconds(askTimeout))
                done()
            }
        }
    }

    private var canStart: Bool {
        guard isSignedIn else { message = "Open Progressa on your iPhone and sign in first."; return false }
        guard !isStopping else { message = "The last workout is still being saved."; return false }
        return !isStarting && !isAskingPhone && workout == nil && recording == nil
    }

    /// Records the workout that is going on. The user asks for it, or the phone did.
    func recordHere() async {
        guard let workout, workout.activity == .strength, recording == nil, let userId = phone.userId else { return }
        await record(WatchRecordingRequest(workoutId: workout.id, userId: userId, activity: .strength, isIndoor: true,
                                           startedAt: workout.startedAt, title: workout.title))
    }

    private func record(_ request: WatchRecordingRequest) async {
        guard !isStarting, !isStopping else { return }
        isStarting = true
        saved.recording = request
        refresh()
        do {
            try await recorder.start(request)
            isStarting = false
            measured()
            // Finished or thrown away while it was starting.
            if let current = saved.recording, current.end != nil || current.isDiscarded { await stopRecording(at: current.end) }
        } catch {
            isStarting = false
            saved.recording = nil
            live = nil
            message = error.localizedDescription
            refresh()
        }
    }

    // MARK: Strength

    var haptic: (() -> Void)?

    func addExercise(_ exercise: WatchExercise) {
        guard let workout else { return }
        var new = exercise.copy()
        new.sets = []
        add(.addExercise(new), to: workout.id)
    }

    @discardableResult
    func logSet(_ values: SetValues, in blockId: String) -> Bool {
        guard let workout, values.canBeLogged else { return false }
        add(.logSet(blockId: blockId, setId: WatchLinkID.new(), values: values), to: workout.id)
        haptic?()
        if settings.rest.startsAfterSet { rest.start() }
        return true
    }

    @discardableResult
    func editSet(_ setId: String, in blockId: String, to values: SetValues) -> Bool {
        guard let workout, values.canBeLogged else { return false }
        add(.editSet(blockId: blockId, setId: setId, values: values), to: workout.id)
        return true
    }

    func deleteSet(_ setId: String, in blockId: String) {
        guard let workout else { return }
        add(.deleteSet(blockId: blockId, setId: setId), to: workout.id)
    }

    // MARK: Finishing

    func finish() async {
        let end = now()
        guard let workout else { return }
        rest.stop()
        let isRecorded = isRecordingWorkout
        summary = Summary(id: workout.id, title: workout.title, seconds: end.timeIntervalSince(workout.startedAt),
                          setCount: workout.setCount, volumeKg: workout.volumeKg, isSaving: isRecorded)
        add(.finish(end: end, isRecorded: isRecorded), to: workout.id)
        if isRecorded { await stopRecording(at: end, details: .init(title: workout.title, setCount: workout.setCount, volumeKg: workout.volumeKg)) }
    }

    /// `end` nil: nothing is saved.
    @discardableResult
    private func stopRecording(at end: Date?, details: WatchRecordingDetails? = nil) async -> WatchRecordingResult? {
        guard var request = saved.recording, !isStopping else { return nil }
        request.end = end
        request.isDiscarded = end == nil
        saved.recording = request
        refresh()
        guard !isStarting else { return nil } // `record` finishes it
        isStopping = true
        defer { isStopping = false }
        // The phone keeps strength out of Apple Health when the user asked for that.
        let isKept = request.activity != .strength || phone.savesStrengthToHealth
        guard let end, isKept else {
            await recorder.discard()
            report(WatchRecordingResult(workoutId: request.workoutId, activity: request.activity, start: request.startedAt,
                                        end: end ?? now(), activeSeconds: 0), of: request)
            return nil
        }
        let result = await recorder.finish(request, at: end, details: details ?? .init(title: request.title))
        report(result, of: request)
        return result
    }

    private func recordingStopped(_ result: WatchRecordingResult) {
        guard let request = saved.recording, request.workoutId == result.workoutId, !isStopping else { return }
        message = "Another app started a workout, so Progressa stopped measuring."
        report(result, of: request)
    }

    private func report(_ result: WatchRecordingResult, of request: WatchRecordingRequest) {
        saved.recording = nil
        live = nil
        // A run or ride that was thrown away never existed for the phone.
        if !(request.isOwnOutdoor && request.isDiscarded) { add(.recorded(result), to: request.workoutId, userId: request.userId) } else { refresh() }
        if summary?.id == result.workoutId {
            summary?.result = result
            summary?.isSaving = false
        }
    }

    // MARK: Settings and rest

    func change(_ change: (inout WatchSettings) -> Void) {
        var new = settings
        change(&new)
        guard new != settings else { return }
        new.changedAt = now()
        saved.settings = new
        rest.settings = new.rest
        saved.outbox.removeAll { if case .settings = $0.action { return true } else { return false } }
        guard isSignedIn else { return refresh() }
        add(.settings(new), to: "")
    }

    private func restChanged(_ countdown: RestCountdown?) {
        saved.restChangedAt = now()
        storage.write(saved, Self.storageKey)
        sendRest()
    }

    private func sendRest() {
        guard transport.isReachable else { return }
        transport.send(.rest(RestState(countdown: rest.countdown, changedAt: saved.restChangedAt)), reply: nil)
    }

    // MARK: Sending

    private func add(_ action: WatchEvent.Action, to workoutId: String, userId: String? = nil) {
        guard let userId = userId ?? phone.userId else { return }
        saved.outbox.append(WatchEvent(id: UUID(), userId: userId, workoutId: workoutId, date: now(), action: action))
        refresh()
        flush()
    }

    private func connectionChanged() {
        if isReachable != transport.isReachable { isReachable = transport.isReachable }
        if isReachable {
            if rest.countdown != nil || saved.restChangedAt > phone.rest.changedAt { sendRest() }
            if outbox.isEmpty {
                transport.send(.hello) { [weak self] in if let packet = $0 { self?.receive(packet) } }
            }
        }
        flush()
    }

    /// Sends what the phone has not confirmed. Sending something twice is harmless: the phone knows the ids.
    private func flush() {
        let pending = Array(outbox.prefix(40))
        guard !pending.isEmpty, !isSending else { return }
        guard transport.isReachable else { return queue() }
        isSending = true
        transport.send(.events(pending)) { [weak self] answer in
            guard let self else { return }
            self.isSending = false
            guard let answer else { return self.queue() }
            self.receive(answer)
            // Added while this was on its way.
            let sent = Set(pending.map(\.id))
            if self.outbox.prefix(40).contains(where: { !sent.contains($0.id) }) { self.flush() }
        }
    }

    /// The system delivers these when it can, also when this app is not running.
    private func queue() {
        let new = outbox.filter { !saved.queued.contains($0.id) }
        guard !new.isEmpty else { return }
        for start in stride(from: 0, to: new.count, by: 40) {
            let part = Array(new[start..<min(start + 40, new.count)])
            if transport.queue(.events(part)) { saved.queued.formUnion(part.map(\.id)) }
        }
        storage.write(saved, Self.storageKey)
    }

    private func measured() {
        live = recorder.live
        // A new heart rate goes at once, or the phone would always be one reading behind.
        guard let live, live.heartRateDate != heartRateSentDate || now().timeIntervalSince(liveSentAt) >= Self.liveInterval else { return }
        liveSentAt = now()
        heartRateSentDate = live.heartRateDate
        guard transport.isReachable else { return }
        transport.send(.live(live), reply: nil)
    }

    // MARK: Receiving

    private func receive(_ packet: WatchPacket) {
        guard case .state(let state) = packet else { return }
        adopt(state)
    }

    private func adopt(_ state: PhoneState) {
        // Older than what is here, unless the phone's clock was set back since.
        guard state.sentAt >= phone.sentAt || phone.sentAt > now().addingTimeInterval(60) else { return }
        let before = saved.outbox.count
        saved.phone = state
        let handled = Set(state.handled)
        saved.outbox.removeAll { handled.contains($0.id) }
        saved.queued.formIntersection(saved.outbox.map(\.id))
        if state.settings.changedAt > settings.changedAt {
            saved.settings = state.settings
            rest.settings = state.settings.rest
        }
        if state.rest.changedAt > saved.restChangedAt {
            saved.restChangedAt = state.rest.changedAt
            rest.adopt(state.rest.countdown)
        }
        refresh()
        if saved.outbox.count < before { flush() }

        let old = state.recordingsToDelete.filter { !deleted.contains($0) }
        if !old.isEmpty {
            deleted.formUnion(old)
            Task { await recorder.delete(old) }
        }
        guard isReady else { return }
        followPhone()
        if phoneAskedAt != nil { Task { await startForPhone() } }
    }

    /// The recording ends together with the phone's workout.
    private func followPhone() {
        guard let request = saved.recording, request.activity == .strength, request.end == nil, !request.isDiscarded else { return }
        if request.userId != phone.userId {
            // Signed out: what was measured stays in Apple Health.
            Task { await stopRecording(at: now()) }
        } else if let ended = phone.ended.last(where: { $0.id == request.workoutId }) {
            Task { await stopRecording(at: ended.end) }
        } else if let workout, workout.id != request.workoutId {
            Task { await stopRecording(at: now()) }
        }
    }
}
