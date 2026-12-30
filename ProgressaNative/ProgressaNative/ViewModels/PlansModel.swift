import Foundation

/// The training plans of the signed-in user. Every edit is saved on the phone first and then sent;
/// the server's copy stays the only real one (see TrainingPlanService).
@MainActor
final class PlansModel: ObservableObject {
    enum SyncState: Equatable { case idle, syncing, synced, offline, failed(String) }

    /// Everything, as the server has it: also the runs and rides Progressa does not show. Edits
    /// change this copy, so those stay in it.
    @Published private(set) var stored = StoredPlans() { didSet { library = stored.current.strengthOnly } }
    /// What the screens show.
    private(set) var library = TrainingPlanLibrary()
    @Published private(set) var syncState: SyncState = .idle
    /// Something the user has to know; shown by the app's one alert.
    private(set) var message: String? { didSet { if let message { onMessage(message) } } }
    var onMessage: (String) -> Void = { _ in }

    /// A usable sign-in; `true` asks for a new token after the server refused the current one.
    var session: (Bool) async -> ProgressaSession? = { _ in nil }

    private(set) var userId: String?
    private let service: any TrainingPlanServing
    private let store: TrainingPlanStore
    /// The request that is running; the others wait, so answers never arrive out of order.
    private var running: Task<Bool, Never>?

    init(service: any TrainingPlanServing = TrainingPlanService(), store: TrainingPlanStore = TrainingPlanStore()) {
        self.service = service
        self.store = store
    }

    /// The whole plan, with the days that are not shown. Only to schedule it.
    func wholePlan(_ id: String) -> TrainingPlan? { stored.current.plan(id) }
    func hiddenChanges(in proposal: PlanChangeProposal) -> Set<Int> { stored.current.hiddenChanges(in: proposal) }
    var hasUnsyncedChanges: Bool { stored.hasUnsyncedChanges }

    // MARK: Whose plans

    /// Called on every change of user. Plans of the previous user leave the phone, unless edits
    /// were never sent: those stay in that user's protected file until they sign in again.
    func open(userId next: String?) {
        guard next != userId else { return }
        if let userId, !hasUnsyncedChanges { store.clear(userId: userId) }
        running?.cancel(); running = nil
        userId = next
        stored = next.flatMap { store.load(userId: $0) } ?? StoredPlans()
        syncState = .idle
        message = nil
    }

    /// The account is gone: nothing left to send.
    func forget() {
        if let userId { store.clear(userId: userId) }
        stored = StoredPlans()
    }

    // MARK: Sync

    /// Sends what changed here and gets the rest. A second caller waits for the first and only
    /// starts again when something is still unsent.
    func sync() async {
        if let running {
            _ = await running.value
            guard hasUnsyncedChanges, self.running == nil, syncState == .synced else { return }
        }
        guard let userId else { return }
        _ = await run { await self.runSync(userId: userId) }
    }

    private func run(_ operation: @escaping @MainActor () async -> Bool) async -> Bool {
        let task = Task { @MainActor in
            let result = await operation()
            if !Task.isCancelled { running = nil }
            return result
        }
        running = task
        return await task.value
    }

    private func runSync(userId: String) async -> Bool {
        syncState = .syncing
        do {
            // More than one round only when something was edited during the request, or to resend
            // after an earlier upload got no answer.
            for _ in 0..<4 {
                let sent = stored.current
                let changes = PlanChanges(from: stored.base, to: sent)
                if !changes.isEmpty { stored.unanswered = changes.plans + stored.unanswered.filter { old in !changes.plans.contains(old) }; persist() }
                let response = try await withSession(userId) { session in
                    changes.isEmpty ? try await self.service.fetch(session: session) : try await self.service.upload(changes, session: session)
                }
                guard self.userId == userId, !Task.isCancelled else { return false }
                receive(response, sent: sent, changes: changes)
                if !hasUnsyncedChanges { break }
            }
            syncState = .synced
            return true
        } catch {
            guard self.userId == userId, !Task.isCancelled else { return false }
            syncState = error is URLError ? .offline : .failed(error.localizedDescription)
            return false
        }
    }

    private func receive(_ response: PlanSyncResponse, sent: TrainingPlanLibrary, changes: PlanChanges) {
        let server = response.library
        let known = Set(stored.base.plans.map(\.id))
        var conflicts = Set(response.conflicts ?? [])
        // The server holds an edit of ours whose answer got lost, so our newer edit still counts.
        let ours = conflicts.filter { id in
            guard let plan = server.plan(id) else { return false }
            return stored.unanswered.contains { $0.id == id && $0.hasSameContent(as: plan) }
        }
        conflicts.subtract(ours)
        var next = server
        if !ours.isEmpty { next = changes.applied(to: next, skipping: conflicts.union(changes.plans.map(\.id)).subtracting(ours)) { _ in false } }
        // Edits made while the request was on its way.
        next = PlanChanges(from: sent, to: stored.current).applied(to: next, skipping: conflicts) { id in sent.plan(id) == nil }

        let gone = changes.plans.filter { known.contains($0.id) && server.plan($0.id) == nil }
        let lost = conflicts.compactMap { server.plan($0)?.name }.sorted()
        if !lost.isEmpty {
            message = "\(lost.joined(separator: ", ")) was changed somewhere else in the meantime. That newer version is kept; your last edit to it is not saved."
        } else if !gone.isEmpty {
            message = "\(gone.map(\.name).joined(separator: ", ")) was deleted somewhere else."
        }
        stored = StoredPlans(base: server, current: next, unanswered: [], syncedAt: .now)
        persist()
    }

    /// Accept, dismiss or undo a proposal; `changeIndexes` nil accepts every change. Needs a
    /// connection: the server applies it.
    func respond(to proposalId: String, action: PlanProposalAction, changeIndexes: [Int]? = nil) async -> Bool {
        guard let userId else { return false }
        await sync()
        guard !hasUnsyncedChanges, syncState == .synced, running == nil else {
            message = "Progressa could not reach your plans. Check your connection and try again."
            return false
        }
        let done = await run { await self.runRespond(userId: userId, proposalId: proposalId, action: action, changeIndexes: changeIndexes) }
        // A refusal usually means the plan changed; show how it is now. Also sends edits made meanwhile.
        if !done || hasUnsyncedChanges { await sync() }
        return done
    }

    private func runRespond(userId: String, proposalId: String, action: PlanProposalAction, changeIndexes: [Int]?) async -> Bool {
        do {
            let response = try await withSession(userId) {
                try await self.service.respond(to: proposalId, action: action, changeIndexes: changeIndexes, session: $0)
            }
            guard self.userId == userId, !Task.isCancelled else { return false }
            receive(response, sent: stored.base, changes: PlanChanges())
            return true
        } catch {
            guard self.userId == userId else { return false }
            message = "The plan was not updated. \(error is URLError ? "Check your connection and try again." : error.localizedDescription)"
            return false
        }
    }

    private func withSession<T>(_ userId: String, _ request: (ProgressaSession) async throws -> T) async throws -> T {
        guard let current = await session(false), current.userId == userId else { throw URLError(.userAuthenticationRequired) }
        do { return try await request(current) }
        catch ProgressaClientError.server(401, _) {
            guard let renewed = await session(true), renewed.userId == userId else { throw URLError(.userAuthenticationRequired) }
            return try await request(renewed)
        }
    }

    private func persist() {
        guard let userId else { return }
        do { try store.save(stored, userId: userId) }
        catch { message = "Your plans could not be saved on this phone." }
    }

    // MARK: Edits

    private func edit(_ change: (inout TrainingPlanLibrary) -> Void) {
        guard userId != nil else { return }
        change(&stored.current)
        persist()
        Task { await sync() }
    }

    func add(_ plan: TrainingPlan) { edit { $0.plans.append(plan) } }

    func save(_ day: PlanDay, planId: String, laterWeeks: Bool) { update(planId) { $0 = $0.saving(day, laterWeeks: laterWeeks) } }

    func remove(_ day: PlanDay, planId: String, laterWeeks: Bool) { update(planId) { $0 = $0.removing(day, laterWeeks: laterWeeks) } }

    /// Changes the whole plan. A day that is no longer in it cannot stay on the calendar.
    func update(_ planId: String, _ change: (inout TrainingPlan) -> Void) {
        edit { library in
            Self.set(planId, in: &library, change)
            guard let plan = library.plan(planId) else { return }
            let dayIds = Set(plan.days.map(\.id))
            library.sessions.removeAll { session in
                guard case let .plan(id, dayId) = session.source, id == planId else { return false }
                return !dayIds.contains(dayId)
            }
        }
    }

    func keep(planId: String) { update(planId) { $0.reviewedAt = Self.now } }

    func delete(planId: String) {
        edit { library in
            library.plans.removeAll { $0.id == planId }
            library.sessions.removeAll { $0.planId == planId }
        }
    }

    /// Puts the plan on the calendar. Its own upcoming sessions are replaced; past ones stay.
    func schedule(planId: String, sessions: [ScheduledSession]) {
        edit { library in
            Self.removeUpcoming(planId, from: &library)
            library.sessions += sessions
            Self.set(planId, in: &library) { $0.status = .scheduled }
        }
    }

    func unschedule(planId: String) {
        edit { library in
            Self.removeUpcoming(planId, from: &library)
            Self.set(planId, in: &library) { $0.status = .draft }
        }
    }

    func archive(planId: String) {
        edit { library in
            Self.removeUpcoming(planId, from: &library)
            Self.set(planId, in: &library) { $0.status = .archived }
        }
    }

    func restore(planId: String) { update(planId) { $0.status = .draft } }

    func add(_ session: ScheduledSession) { edit { $0.sessions.append(session) } }

    /// Returns the id the session has afterwards. One without a plan has no revision that says
    /// which date is newer, so it moves as a new session.
    @discardableResult
    func move(sessionId: String, to date: Date) -> String {
        guard var session = library.sessions.first(where: { $0.id == sessionId }) else { return sessionId }
        session.date = Calendar.current.startOfDay(for: date)
        if session.planId == nil {
            session = ScheduledSession(id: UUID().uuidString, date: session.date, weekNumber: session.weekNumber, source: session.source, notesOverride: session.notesOverride)
        }
        edit { library in
            guard let index = library.sessions.firstIndex(where: { $0.id == sessionId }) else { return }
            library.sessions[index] = session
        }
        return session.id
    }

    func remove(sessionId: String) { edit { $0.sessions.removeAll { $0.id == sessionId } } }

    func saveTemplate(_ training: PlannedTraining, name: String) {
        edit { library in
            library.templates.append(TrainingPlanTemplate(
                id: UUID().uuidString, name: name, sourceLabel: training.subtitle, kind: .strength, runTarget: nil,
                exercises: training.exercises.map { $0.copy() }, createdAt: Self.now
            ))
        }
    }

    func deleteTemplate(id: String) { edit { $0.templates.removeAll { $0.id == id } } }

    func setAssistantMaySchedule(_ allowed: Bool) { edit { $0.assistantMaySchedule = allowed } }

    /// Uses another exercise name everywhere in a plan.
    func renameExercise(planId: String, from old: String, to new: String) {
        guard old != new else { return }
        update(planId) { plan in
            for day in plan.days.indices {
                for index in plan.days[day].exercises.indices where plan.days[day].exercises[index].exerciseName == old {
                    plan.days[day].exercises[index].exerciseName = new
                }
            }
        }
    }

    private static func set(_ planId: String, in library: inout TrainingPlanLibrary, _ change: (inout TrainingPlan) -> Void) {
        guard let index = library.plans.firstIndex(where: { $0.id == planId }) else { return }
        change(&library.plans[index])
    }

    private static func removeUpcoming(_ planId: String, from library: inout TrainingPlanLibrary) {
        let today = Calendar.current.startOfDay(for: .now)
        library.sessions.removeAll { $0.planId == planId && $0.date >= today }
    }

    /// Whole seconds, as dates are stored.
    static var now: Date { Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down)) }
}
