import AuthenticationServices
import CoreLocation
import Foundation
import UIKit

@MainActor
final class ProgressaModel: ObservableObject {
    enum ProfileState: Equatable { case loading, required, complete, failed }

    @Published var session: ProgressaSession? { didSet { if session != nil { isBootstrapped = true }; plans.open(userId: session?.userId); analysis.open(userId: session?.userId) } }
    /// True when this launch restored a session saved by an earlier run (not a fresh install).
    @Published private(set) var launchedWithSavedSession = false
    @Published var profile: ProgressaProfile? {
        didSet { if let profile, profile != oldValue, profile.userId == session?.userId { workoutCache.saveProfile(profile) } }
    }
    /// The user's training plans, with a sync of their own.
    let plans: PlansModel
    /// Training statistics and weekly goals.
    let analysis: AnalysisModel
    /// A plan opened from a progressa://plans/<id> link.
    @Published var linkedPlan: LinkedPlan?
    @Published var profileState: ProfileState = .loading
    @Published var workouts: [ProgressaWorkout] = [] { didSet { live.workoutsChanged() } }
    @Published var workoutRoute: String?
    @Published private(set) var isChangingWorkout = false
    /// Everything that runs during a workout: rest timer, unsaved sets, outdoor recording, Live Activity.
    let live: LiveWorkoutModel
    var activeWorkout: ProgressaWorkout? { workouts.first(where: \.isInProgress) }
    @Published var routines: [ProgressaRoutine] = []
    @Published var routineDetails: [String: ProgressaRoutineDetail] = [:]
    @Published var healthSessions: [ProgressaHealthSession] = []
    @Published var healthMetadata: [String: ProgressaHealthMetadata] = [:]
    @Published var isLoadingHealth = false
    @Published var pendingConnect: QuantivitaConnectRequest?
    @Published var isLoading = false
    @Published var workoutSyncState: WorkoutSyncState = .idle
    @Published var statsSets: [ProgressaSetStat] = []
    @Published var cardioSessions: [ProgressaCardioSession] = []
    @Published var measurements: [ProgressaMeasurement] = []
    @Published var isLoadingStats = false
    @Published var isLoadingMeasurements = false
    @Published var message: String?
    @Published var isUploadingAvatar = false
    @Published var isRecoveringPassword = false

    private let openURL: (URL) -> Void
    private let client: ProgressaClient
    private let workoutService: ProgressaWorkoutServing
    private let workoutCache: WorkoutCache
    private let sessions: any ProgressaSessionStoring
    private let statsMeasurementsService: any ProgressaStatsMeasurementsServing
    private let routineService: any ProgressaRoutineServing
    private let healthKitService: ProgressaHealthKitService
    private let healthMetadataService: ProgressaHealthMetadataService
    private var sessionRefreshTask: Task<ProgressaSession, Error>?

    init(
        client: ProgressaClient = ProgressaClient(),
        workoutService: ProgressaWorkoutServing? = nil,
        workoutCache: WorkoutCache = WorkoutCache(),
        sessions: any ProgressaSessionStoring = ProgressaSessionStore(),
        statsMeasurementsService: any ProgressaStatsMeasurementsServing = StatsMeasurementsService(),
        routineService: any ProgressaRoutineServing = ProgressaRoutineService(),
        healthKitService: ProgressaHealthKitService = ProgressaHealthKitService(),
        healthMetadataService: ProgressaHealthMetadataService = ProgressaHealthMetadataService(),
        plans: PlansModel? = nil,
        live: LiveWorkoutModel? = nil,
        analysis: AnalysisModel? = nil,
        openURL: @escaping (URL) -> Void = { UIApplication.shared.open($0) }
    ) {
        self.openURL = openURL
        self.client = client
        self.workoutService = workoutService ?? client
        self.workoutCache = workoutCache
        self.sessions = sessions
        self.statsMeasurementsService = statsMeasurementsService
        self.routineService = routineService
        self.healthKitService = healthKitService
        self.healthMetadataService = healthMetadataService
        self.plans = plans ?? PlansModel()
        self.live = live ?? LiveWorkoutModel()
        self.analysis = analysis ?? AnalysisModel()
        self.live.attach(to: self)
        self.plans.session = { [weak self] refresh in await self?.validWorkoutSession(forceRefresh: refresh) }
        self.analysis.session = { [weak self] refresh in await self?.validWorkoutSession(forceRefresh: refresh) }
        self.analysis.exerciseLibrary = { [weak self] in await self?.searchExercises("") ?? [] }
        self.plans.onMessage = { [weak self] in self?.message = $0 }
    }

    /// Whether it is known who is signed in.
    private(set) var isBootstrapped = false
    private var bootstrapping: Task<Void, Never>?

    /// The app can be opened and woken by the Apple Watch at the same time; it starts once.
    func bootstrap() async {
        if let bootstrapping { return await bootstrapping.value }
        let task = Task { await runBootstrap() }
        bootstrapping = task
        await task.value
        bootstrapping = nil
        // Before the first unlock after a restart the sign-in cannot be read.
        isBootstrapped = session != nil || UIApplication.shared.isProtectedDataAvailable
        live.watch?.changed()
    }

    /// iOS can start the app in the background for the watch, without any screen.
    func prepareForWatch() async {
        if !isBootstrapped { await bootstrap() }
        guard session != nil else { return }
        if case .fresh = workoutSyncState { return }
        await refreshWorkouts(quietly: true)
    }

    private func runBootstrap() async {
        session = sessions.load()
        launchedWithSavedSession = session != nil
        if let current = session {
            do {
                var valid = current
                // Without a connection the saved sign-in stays, and what is on the phone can be read.
                do { if current.expiresAt.timeIntervalSinceNow < 300 { valid = try await client.refresh(current) } }
                catch where !Self.isSignInRefused(error) {}
                try sessions.save(valid)
                session = valid
                loadCachedWorkouts(userId: valid.userId)
                await loadProfile()
            } catch {
                sessions.clear()
                session = nil
                profile = nil
                profileState = .loading
                message = "Your session expired. Sign in again."
            }
        }
    }

    func signIn(email: String, password: String) async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanEmail.contains("@"), !password.isEmpty else {
            message = "Enter a valid email address and password."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let value = try await client.signIn(email: cleanEmail, password: password)
            try sessions.save(value)
            session = value
            loadCachedWorkouts(userId: value.userId)
            await loadProfile()
        } catch {
            if session != nil { profileState = .failed }
            message = friendly(error)
        }
    }

    func signUp(email: String, password: String, confirmation: String) async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanEmail.contains("@") else { message = "Enter a valid email address."; return }
        guard password.count >= 8 else { message = "Use a password of at least 8 characters."; return }
        guard password == confirmation else { message = "The passwords do not match."; return }
        isLoading = true; defer { isLoading = false }
        do {
            if let value = try await client.signUp(email: cleanEmail, password: password) {
                try sessions.save(value); session = value; await loadProfile()
            } else {
                message = "Account created. Confirm your email address, then sign in."
            }
        } catch { message = friendly(error) }
    }

    func requestPasswordReset(email: String) async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanEmail.contains("@") else { message = "Enter your email address first."; return }
        isLoading = true; defer { isLoading = false }
        do {
            try await client.requestPasswordReset(email: cleanEmail)
            message = "Check your email and open the Progressa password reset link."
        } catch { message = friendly(error) }
    }

    func updateRecoveredPassword(_ password: String, confirmation: String) async -> Bool {
        guard password.count >= 8 else { message = "Use a password of at least 8 characters."; return false }
        guard password == confirmation else { message = "The passwords do not match."; return false }
        guard let session else { message = "The password reset link is no longer valid."; return false }
        isLoading = true; defer { isLoading = false }
        do {
            try await client.updatePassword(password, session: session)
            isRecoveringPassword = false
            signOut()
            message = "Password updated. Sign in with your new password."
            return true
        } catch { message = friendly(error); return false }
    }

    func signInWithApple(idToken: String, nonce: String, fullName: String?) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let value = try await client.signInWithApple(idToken: idToken, nonce: nonce)
            try sessions.save(value)
            session = value
            loadCachedWorkouts(userId: value.userId)
            let existing = try await client.fetchProfile(session: value)
            if existing?.fullName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
               let name = fullName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                profile = try await client.upsertProfile(
                    ProgressaProfile(
                        userId: value.userId, fullName: name,
                        country: existing?.country, birthdate: existing?.birthdate
                    ),
                    session: value
                )
            } else {
                profile = existing
            }
            updateProfileState()
            if profileState == .complete { await refreshWorkouts() }
        } catch {
            if session != nil { profileState = .failed }
            message = friendly(error)
        }
    }

    func appleSignInFailed(_ error: Error) {
        if (error as? ASAuthorizationError)?.code == .canceled {
            message = "Apple sign-in was cancelled."
        } else {
            message = "Apple sign-in failed. Please try again."
        }
    }

    func loadProfile() async {
        guard let session else { return }
        profileState = .loading
        do {
            profile = try await client.fetchProfile(session: session)
            updateProfileState()
            if profileState == .complete { await refreshWorkouts() }
        } catch {
            if error is URLError, let cached = workoutCache.loadProfile(userId: session.userId), cached.isComplete(appleUser: session.isAppleUser) {
                profile = cached
                profileState = .complete
                return
            }
            profileState = .failed
            message = "Your profile could not be loaded. \(friendly(error))"
        }
    }

    func saveProfile(fullName: String, country: String, birthdate: Date) async {
        guard let session else { return }
        let cleanName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard (session.isAppleUser || !cleanName.isEmpty), cleanCountry.count == 2 else {
            message = session.isAppleUser
                ? "Select your country and birthdate."
                : "Enter your name, country and birthdate."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            profile = try await client.upsertProfile(
                ProgressaProfile(
                    userId: session.userId, fullName: cleanName.isEmpty ? nil : cleanName,
                    country: cleanCountry, birthdate: birthdate, heightCm: profile?.heightCm,
                    unitSystem: profile?.unitSystem, sex: profile?.sex, profileVisibility: profile?.profileVisibility
                ),
                session: session
            )
            updateProfileState()
            if profileState == .complete { await refreshWorkouts() }
        } catch { message = friendly(error) }
    }

    func saveProfileSettings(_ value: ProgressaProfile) async -> Bool {
        guard let session, value.userId == session.userId else { return false }
        do { profile = try await client.upsertProfile(value, session: session); updateProfileState(); return true }
        catch { message = friendly(error); return false }
    }

    func uploadAvatar(jpegData: Data) async {
        guard let session = await validWorkoutSession() else { return }
        isUploadingAvatar = true; defer { isUploadingAvatar = false }
        do {
            profile?.avatarPath = try await ProgressaAvatarService.shared.uploadJPEG(
                jpegData, oldPath: profile?.avatarPath, session: session
            )
        } catch { message = "Profile photo upload failed. \(friendly(error))" }
    }

    func removeAvatar() async {
        guard let session = await validWorkoutSession() else { return }
        isUploadingAvatar = true; defer { isUploadingAvatar = false }
        do {
            try await ProgressaAvatarService.shared.remove(path: profile?.avatarPath, session: session)
            profile?.avatarPath = nil
        } catch { message = "Profile photo could not be removed. \(friendly(error))" }
    }

    func deleteAccount() async -> Bool {
        isLoading = true; defer { isLoading = false }
        guard let session = await validWorkoutSession() else { return false }
        do { try await client.deleteAccount(session: session); plans.forget(); signOut(); return true }
        catch { message = "Account deletion failed. \(friendly(error))"; return false }
    }

    func signOut() {
        if let userId = session?.userId { workoutCache.clear(userId: userId) }
        sessions.clear()
        session = nil
        profile = nil
        profileState = .loading
        workoutRoute = nil
        linkedPlan = nil
        live.signedOut()
        workouts = []
        routines = []
        routineDetails = [:]
        healthSessions = []
        healthMetadata = [:]
        statsSets = []
        cardioSessions = []
        measurements = []
        Task { await ProgressaAvatarService.shared.clearCache() }
    }

    var statsSummary: ProgressaStatsSummary { .calculate(statsSets) }

    var measurementUnitSystem: MeasurementUnitSystem {
        MeasurementUnitSystem(rawValue: profile?.unitSystem ?? "metric") ?? .metric
    }

    var workoutWeightUnit: String { measurementUnitSystem == .imperial ? "lb" : "kg" }

    func workoutWeightForDisplay(_ kilograms: Double) -> Double {
        measurementUnitSystem == .imperial ? kilograms * 2.204_622_621_8 : kilograms
    }

    func workoutWeightForStorage(_ displayed: Double) -> Double {
        measurementUnitSystem == .imperial ? displayed / 2.204_622_621_8 : displayed
    }

    func workoutWeightText(_ kilograms: Double) -> String {
        "\(workoutWeightForDisplay(kilograms).formatted()) \(workoutWeightUnit)"
    }

    func refreshStats() async {
        guard let session, !isLoadingStats else { return }
        isLoadingStats = true
        defer { isLoadingStats = false }
        do {
            statsSets = try await statsMeasurementsService.fetchAllSets(session: session)
        } catch {
            message = "Strength statistics could not be loaded. \(friendly(error))"
        }
        do {
            cardioSessions = try await statsMeasurementsService.fetchCardio(session: session)
        } catch {
            if statsSets.isEmpty { message = "Cardio statistics could not be loaded. \(friendly(error))" }
        }
    }

    func refreshMeasurements() async {
        guard let session, !isLoadingMeasurements else { return }
        isLoadingMeasurements = true
        defer { isLoadingMeasurements = false }
        do {
            measurements = try await statsMeasurementsService.fetchMeasurements(session: session)
        } catch { message = "Measurements could not be loaded. \(friendly(error))" }
    }

    @discardableResult
    func addMeasurement(type: ProgressaMeasurementType, displayedValue: Double, measuredAt: Date, note: String?) async -> Bool {
        guard let session, displayedValue.isFinite, type.displayRange.contains(displayedValue) else {
            let unit = measurementUnitSystem.unit(for: type)
            message = "Enter a value between \(type.displayRange.lowerBound.formatted()) and \(type.displayRange.upperBound.formatted()) \(unit)."
            return false
        }
        isLoadingMeasurements = true
        defer { isLoadingMeasurements = false }
        do {
            let stored = measurementUnitSystem.storageValue(displayedValue, type: type)
            let value = try await statsMeasurementsService.addMeasurement(
                type: type, value: stored, measuredAt: measuredAt, note: note, session: session
            )
            replaceMeasurement(value)
            // Saved in Progressa either way; Apple Health is extra and may be refused.
            do { try await healthKitService.saveMeasurement(value) }
            catch { message = "Saved. Apple Health did not accept it; allow Progressa to write body measurements in the Health app." }
            return true
        } catch { message = "Measurement could not be saved. \(friendly(error))"; return false }
    }

    @discardableResult
    func updateMeasurementNote(id: String, note: String?) async -> Bool {
        guard let session else { return false }
        do {
            replaceMeasurement(try await statsMeasurementsService.updateMeasurementNote(id: id, note: note, session: session))
            return true
        } catch { message = "The note could not be saved. \(friendly(error))"; return false }
    }

    func deleteMeasurement(id: String) async {
        guard let session else { return }
        do {
            try await statsMeasurementsService.deleteMeasurement(id: id, session: session)
            if let removed = measurements.first(where: { $0.id == id }) { await healthKitService.deleteMeasurement(removed) }
            measurements.removeAll { $0.id == id }
        } catch { message = "The measurement could not be deleted. \(friendly(error))" }
    }

    func refreshWorkouts(quietly: Bool = false) async {
        guard let session = await validWorkoutSession() else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            // Not uniqueKeysWithValues: a cache written by an older build can hold the same
            // workout twice, and that must not crash the app on launch.
            let existingDetails = Dictionary(workouts.map { ($0.id, $0.exercises) }, uniquingKeysWith: { first, _ in first })
            workouts = try await workoutService.fetchWorkouts(session: session).map { header in
                var workout = header
                if let exercises = existingDetails[header.id], !exercises.isEmpty { workout.exercises = exercises }
                return workout
            }
            workouts.sort { $0.createdAt > $1.createdAt }
            let syncedAt = Date.now
            // The cache is locked together with the phone; that is no reason to call the app offline.
            try? workoutCache.save(workouts, userId: session.userId, at: syncedAt)
            workoutSyncState = .fresh(syncedAt)
        } catch {
            if workouts.isEmpty { loadCachedWorkouts(userId: session.userId) }
            workoutSyncState = .cached(workoutCache.load(userId: session.userId)?.savedAt)
            guard !quietly else { return }
            message = workouts.isEmpty
                ? "Workouts could not be loaded. Check your connection and try again."
                : "Offline: cached workouts are still shown."
        }
    }

    func loadRoutines() async {
        guard let session = await validWorkoutSession() else { return }
        do { routines = try await routineService.list(session: session) }
        catch { message = "Routines could not be loaded. \(friendly(error))" }
    }

    func loadHealthMetadata(workoutId: String) async {
        guard let session = await validWorkoutSession() else { return }
        do {
            if let value = try await healthMetadataService.metadata(workoutId: workoutId, session: session) {
                healthMetadata[workoutId] = value
            } else { healthMetadata[workoutId] = nil }
        } catch { message = "Apple Health details could not be loaded." }
    }

    /// Local Apple Health GPS route for a linked/imported workout, matched on its time window.
    func healthRoute(for metadata: ProgressaHealthMetadata) async -> [CLLocationCoordinate2D] {
        await healthKitService.routeCoordinates(matching: metadata.start, end: metadata.end)
    }

    func prepareRecordingAuthorization() async {
        try? await healthKitService.requestRecordingAuthorization()
    }

    /// Saves a recorded workout in Apple Health and Progressa and opens it. Returns what went wrong
    /// when it is saved nowhere, so the recording can be kept.
    func saveRecording(_ recording: OutdoorRecording, inHealth: Bool) async -> String? {
        let health: ProgressaHealthSession
        if inHealth {
            do { health = try await healthKitService.saveRecordedWorkout(recording) }
            catch { return "Apple Health did not accept this workout. Allow Progressa to write workouts in the Health app, or save it in Progressa only." }
        } else {
            health = ProgressaHealthSession(
                workoutUUID: UUID(), start: recording.track.startedAt, end: recording.end,
                activityType: ProgressaHealthKitService.activityName(recording.activity.hkType), calories: nil,
                distanceMeters: recording.track.distanceMeters, activeSeconds: Int(recording.activeSeconds)
            )
        }
        if let id = await importHealthSession(health) { workoutRoute = id; return nil }
        guard inHealth else { message = nil; return "The workout could not be saved. Check your connection and try again." }
        message = "Your workout is saved in Apple Health, but could not be added to Progressa. Import it later with + in Workouts."
        return nil
    }

    /// Links a workout found in Apple Health without the user asking. A link they made themselves stays.
    func linkFoundHealthSession(_ health: ProgressaHealthSession, workoutId: String, replacing: Bool) async -> Bool {
        guard let session = await validWorkoutSession() else { return false }
        do {
            if !replacing, let existing = try await healthMetadataService.metadata(workoutId: workoutId, session: session) {
                healthMetadata[workoutId] = existing
                return false
            }
            healthMetadata[workoutId] = try await healthMetadataService.link(workoutId: workoutId, health: health, heartRate: heartRate(of: health), session: session)
            return true
        } catch { return false }
    }

    /// Heart rate is extra; without access the workout itself still counts.
    private func heartRate(of health: ProgressaHealthSession) async -> (Double?, Double?) {
        if health.averageHeartRate != nil { return (health.averageHeartRate, health.maxHeartRate) }
        return (try? await healthKitService.heartRate(start: health.start, end: health.end)) ?? (nil, nil)
    }

    func browseHealthSessions(around: Date) async {
        isLoadingHealth = true; defer { isLoadingHealth = false }
        do {
            try await healthKitService.requestAuthorization()
            healthSessions = try await healthKitService.sessions(around: around, days: 2)
        } catch { healthSessions = []; message = "Apple Health access is required to browse workouts." }
    }

    func linkHealthSession(_ health: ProgressaHealthSession, workoutId: String) async -> Bool {
        guard let session = await validWorkoutSession() else { return false }
        isLoadingHealth = true; defer { isLoadingHealth = false }
        do {
            let heartRate = try await healthKitService.heartRate(start: health.start, end: health.end)
            healthMetadata[workoutId] = try await healthMetadataService.link(
                workoutId: workoutId, health: health, heartRate: heartRate, session: session
            )
            return true
        } catch { message = "The Apple Health workout could not be linked. \(friendly(error))"; return false }
    }

    func unlinkHealthSession(workoutId: String) async {
        guard let session = await validWorkoutSession() else { return }
        do { try await healthMetadataService.unlink(workoutId: workoutId, session: session); healthMetadata[workoutId] = nil }
        catch { message = "The Apple Health link could not be removed." }
    }

    /// `id` is the workout id made on the Apple Watch, so importing again cannot add it twice.
    func importHealthSession(_ health: ProgressaHealthSession, id: String? = nil, quietly: Bool = false) async -> String? {
        guard let session = await validWorkoutSession() else { return nil }
        isLoadingHealth = true; defer { isLoadingHealth = false }
        do {
            let workout = try await healthMetadataService.importWorkout(health: health, id: id, heartRate: heartRate(of: health), session: session)
            replace(workout)
            try? workoutCache.save(workouts, userId: session.userId)
            await loadHealthMetadata(workoutId: workout.id)
            return workout.id
        } catch { if !quietly { message = "The Apple Health workout could not be imported. \(friendly(error))" }; return nil }
    }

    func loadRoutine(id: String) async -> ProgressaRoutineDetail? {
        guard let session = await validWorkoutSession(),
              let routine = routines.first(where: { $0.id == id }) else { return nil }
        do {
            let detail = try await routineService.detail(routine, session: session)
            routineDetails[id] = detail
            return detail
        } catch { message = "The routine could not be loaded. \(friendly(error))"; return nil }
    }

    func createRoutine(name: String) async -> ProgressaRoutine? {
        guard let session = await validWorkoutSession() else { return nil }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        do {
            let routine = try await routineService.create(name: clean, session: session)
            routines.insert(routine, at: 0)
            routineDetails[routine.id] = ProgressaRoutineDetail(routine: routine, exercises: [], sets: [])
            return routine
        } catch { message = "The routine could not be created. \(friendly(error))"; return nil }
    }

    func renameRoutine(id: String, name: String) async -> Bool {
        guard let session = await validWorkoutSession() else { return false }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        do {
            try await routineService.rename(id: id, name: clean, session: session)
            if let index = routines.firstIndex(where: { $0.id == id }) { routines[index].name = clean }
            if var detail = routineDetails[id] { detail.routine.name = clean; routineDetails[id] = detail }
            return true
        } catch { message = "The routine could not be renamed. \(friendly(error))"; return false }
    }

    func deleteRoutine(id: String) async {
        guard let session = await validWorkoutSession() else { return }
        do {
            try await routineService.delete(id: id, session: session)
            routines.removeAll { $0.id == id }; routineDetails[id] = nil
        } catch { message = "The routine could not be deleted. \(friendly(error))" }
    }

    func addRoutineExercise(routineId: String, exercise: ProgressaExerciseLibraryItem) async -> Bool {
        guard let session = await validWorkoutSession(), var detail = routineDetails[routineId] else { return false }
        do {
            detail.exercises.append(try await routineService.addExercise(
                routineId: routineId, exercise: exercise, sortOrder: detail.exercises.count, session: session
            ))
            routineDetails[routineId] = detail
            return true
        } catch { message = "The exercise could not be added to the routine. \(friendly(error))"; return false }
    }

    func deleteRoutineExercise(routineId: String, entryId: String) async {
        guard let session = await validWorkoutSession(), var detail = routineDetails[routineId] else { return }
        do {
            try await routineService.deleteExercise(id: entryId, session: session)
            detail.exercises.removeAll { $0.id == entryId }
            detail.sets.removeAll { $0.routineExerciseId == entryId }
            routineDetails[routineId] = detail
        } catch { message = "The exercise could not be removed. \(friendly(error))" }
    }

    func moveRoutineExercises(routineId: String, from source: IndexSet, to destination: Int) async {
        guard let session = await validWorkoutSession(), var detail = routineDetails[routineId] else { return }
        let previous = detail.exercises
        detail.exercises.move(fromOffsets: source, toOffset: destination)
        for index in detail.exercises.indices { detail.exercises[index].sortOrder = index }
        routineDetails[routineId] = detail
        do { try await routineService.reorderExercises(detail.exercises, session: session) }
        catch { detail.exercises = previous; routineDetails[routineId] = detail; message = "The routine order could not be saved." }
    }

    func addRoutineSet(routineId: String, entryId: String, input: ProgressaSetInput) async -> Bool {
        guard input.isValidForEntry, let session = await validWorkoutSession(),
              var detail = routineDetails[routineId], let entry = detail.exercises.first(where: { $0.id == entryId }) else { return false }
        do {
            let order = detail.sets.filter { $0.routineExerciseId == entryId }.count
            detail.sets.append(try await routineService.addSet(
                routineId: routineId, entry: entry, input: input, sortOrder: order, session: session
            ))
            routineDetails[routineId] = detail
            return true
        } catch { message = "The routine set could not be added. \(friendly(error))"; return false }
    }

    func updateRoutineSet(routineId: String, setId: String, input: ProgressaSetInput) async -> Bool {
        guard input.isValidForEntry, let session = await validWorkoutSession(), var detail = routineDetails[routineId],
              let index = detail.sets.firstIndex(where: { $0.id == setId }) else { return false }
        do {
            try await routineService.updateSet(id: setId, input: input, session: session)
            detail.sets[index].reps = input.reps; detail.sets[index].weightKg = input.weightKg
            detail.sets[index].rir = input.rir.map(Int.init); detail.sets[index].side = input.side
            routineDetails[routineId] = detail
            return true
        } catch { message = "The routine set could not be updated. \(friendly(error))"; return false }
    }

    func deleteRoutineSet(routineId: String, setId: String) async {
        guard let session = await validWorkoutSession(), var detail = routineDetails[routineId] else { return }
        do {
            try await routineService.deleteSet(id: setId, session: session)
            detail.sets.removeAll { $0.id == setId }; routineDetails[routineId] = detail
        } catch { message = "The routine set could not be deleted. \(friendly(error))" }
    }

    func refreshWorkout(id: String) async {
        guard let session = await validWorkoutSession() else { return }
        do {
            guard let workout = try await workoutService.fetchWorkout(id: id, session: session) else { return }
            replace(workout)
            let syncedAt = Date.now
            try workoutCache.save(workouts, userId: session.userId, at: syncedAt)
            workoutSyncState = .fresh(syncedAt)
        } catch {
            workoutSyncState = .cached(workoutCache.load(userId: session.userId)?.savedAt)
        }
    }

    func createWorkout(title: String, createdAt: Date, exercises: [ProgressaExerciseInput]) async -> String? {
        if let activeWorkout {
            guard exercises.isEmpty else { message = "Finish your current workout before starting a routine."; return nil }
            return activeWorkout.id
        }
        guard !isChangingWorkout else { return nil }
        isChangingWorkout = true
        defer { isChangingWorkout = false }
        guard let session = await validWorkoutSession() else { return nil }
        guard exercises.allSatisfy({ $0.sets.allSatisfy(\.isValidForEntry) }) else {
            message = "Every set needs positive reps, non-negative weight and RIR between 0 and 10."
            return nil
        }
        var createdID: String?
        do {
            var workout = try await workoutService.createWorkout(title: title, createdAt: createdAt, session: session)
            createdID = workout.id
            for (index, input) in exercises.enumerated() {
                workout.exercises.append(try await workoutService.addExercise(
                    input, workoutId: workout.id, sortOrder: index, session: session
                ))
            }
            replace(workout)
            try? workoutCache.save(workouts, userId: session.userId)
            return workout.id
        } catch {
            if let createdID { try? await workoutService.deleteWorkout(id: createdID, session: session) }
            // Started on another device: the server allows one workout at a time.
            else if case ProgressaClientError.server(409, _) = error {
                await refreshWorkouts()
                if let activeWorkout {
                    message = "“\(activeWorkout.title)” is still in progress. Continue, finish or discard it in Workouts first."
                    return nil
                }
            }
            message = "The workout could not be saved. No partial workout was kept. \(friendly(error))"
            return nil
        }
    }

    /// Adds a workout started on the Apple Watch, under the ids made there. Safe to call again: what
    /// is there already is skipped. False when it has to wait, for a connection or for another workout.
    func addWatchWorkout(id: String, title: String, startedAt: Date, exercises: [WatchExercise]) async -> Bool {
        if workouts.first(where: { $0.id == id }) == nil {
            guard activeWorkout == nil, !isChangingWorkout, let session = await validWorkoutSession() else { return false }
            isChangingWorkout = true
            defer { isChangingWorkout = false }
            do {
                replace(try await workoutService.createWorkout(id: id, title: title, createdAt: startedAt, session: session))
            } catch ProgressaClientError.server(409, _) {
                // It arrived before, or another workout is in progress on the server.
                guard let existing = try? await workoutService.fetchWorkout(id: id, session: session) else { await refreshWorkouts(quietly: true); return false }
                replace(existing)
            } catch { return false }
            try? workoutCache.save(workouts, userId: session.userId)
        }
        for exercise in exercises {
            guard await addWatchExercise(exercise, workoutId: id) else { return false }
        }
        return true
    }

    func addWatchExercise(_ exercise: WatchExercise, workoutId: String) async -> Bool {
        guard let session = await validWorkoutSession(), let workout = workouts.first(where: { $0.id == workoutId }) else { return false }
        if !workout.exercises.contains(where: { $0.id == exercise.id }) {
            let item = ProgressaExerciseLibraryItem(id: exercise.exerciseId, name: exercise.name, muscleGroup: exercise.muscleGroup, weightType: exercise.weightType, isBuiltin: false)
            do {
                let added = try await workoutService.addExercise(
                    ProgressaExerciseInput(exercise: item, sets: [], blockId: exercise.id), workoutId: workoutId, sortOrder: workout.exercises.count, session: session
                )
                guard let index = workouts.firstIndex(where: { $0.id == workoutId }) else { return false }
                workouts[index].exercises.append(added)
                try? workoutCache.save(workouts, userId: session.userId)
            } catch ProgressaClientError.server(409, _) {
                guard let existing = try? await workoutService.fetchWorkout(id: workoutId, session: session),
                      existing.exercises.contains(where: { $0.id == exercise.id }) else { return false }
                replace(existing)
            } catch { return false }
        }
        for set in exercise.sets where set.values.canBeLogged {
            guard self.workout(id: workoutId)?.exercises.first(where: { $0.id == exercise.id })?.sets.contains(where: { $0.id == set.id }) == false else { continue }
            guard await logSet(set.values, id: set.id, workoutId: workoutId, blockId: exercise.id) else { return false }
        }
        return true
    }

    /// The workout as the server has it now. False when the server could not be asked.
    func reloadForWatch(id: String) async -> Bool {
        guard let session = await validWorkoutSession() else { return false }
        do {
            if let found = try await workoutService.fetchWorkout(id: id, session: session) { replace(found) }
            return true
        } catch { return false }
    }

    /// The exercises from the library that carry these names, by the name in the plan.
    func matchExercises(_ names: [String]) async throws -> [String: ProgressaExerciseLibraryItem] {
        guard let session = await validWorkoutSession() else { throw URLError(.userAuthenticationRequired) }
        var matches: [String: ProgressaExerciseLibraryItem] = [:]
        for name in Set(names) {
            matches[name] = try await workoutService.fetchExercises(query: name, session: session)
                .first { PlannedWorkout.sameName($0.name, name) }
        }
        return matches
    }

    /// Starts a normal workout with the planned exercises and sets. The plan itself stays as it is.
    func startPlannedWorkout(_ training: PlannedTraining, exercises: [String: ProgressaExerciseLibraryItem]) async -> String? {
        guard activeWorkout == nil else { message = "Finish your current workout before starting a planned one."; return nil }
        guard let session = await validWorkoutSession() else {
            if self.session != nil { message = "Starting a planned workout needs a connection." }
            return nil
        }
        var inputs: [ProgressaExerciseInput] = []
        for planned in training.exercises {
            guard let exercise = exercises[planned.exerciseName] else {
                message = "Choose an exercise for “\(planned.exerciseName)” first."
                return nil
            }
            let previous = (try? await workoutService.previousSetStructure(exercise.id, session: session)) ?? []
            inputs.append(ProgressaExerciseInput(exercise: exercise, sets: PlannedWorkout.sets(for: planned, previous: previous)))
        }
        return await createWorkout(title: training.title, createdAt: .now, exercises: inputs)
    }

    @discardableResult
    func saveWorkoutTiming(id: String, startedAt: Date, endedAt: Date?) async -> Bool {
        guard !isChangingWorkout else { return false }
        isChangingWorkout = true
        defer { isChangingWorkout = false }
        guard let session = await validWorkoutSession() else { return false }
        guard startedAt <= .now, endedAt == nil || (endedAt! >= startedAt && endedAt! <= .now) else {
            message = "The end must be after the start, and workout times cannot be in the future."
            return false
        }
        do {
            var updated = try await workoutService.updateWorkoutTiming(id: id, startedAt: startedAt, endedAt: endedAt, session: session)
            let before = workouts.first(where: { $0.id == id })
            updated.exercises = before?.exercises ?? []
            replace(updated)
            try? workoutCache.save(workouts, userId: session.userId)
            live.timingChanged(from: before, to: updated)
            return true
        } catch {
            message = "Workout times could not be saved. Keep the workout open and try again. \(friendly(error))"
            return false
        }
    }

    func addSequence(workoutId: String, exercises: [ProgressaExerciseLibraryItem], rounds: Int) async -> Bool {
        guard !isChangingWorkout else { return false }
        isChangingWorkout = true
        defer { isChangingWorkout = false }
        guard let session = await validWorkoutSession() else { return false }
        guard (2...12).contains(exercises.count), (1...20).contains(rounds) else { return false }
        do {
            try await workoutService.addSequence(workoutId: workoutId, exerciseIDs: exercises.map(\.id), rounds: rounds, session: session)
            await refreshWorkout(id: workoutId)
            return true
        } catch { message = "The sequence could not be added. \(friendly(error))"; return false }
    }

    func searchExercises(_ query: String) async -> [ProgressaExerciseLibraryItem] {
        guard let session = await validWorkoutSession() else { return [] }
        do { return try await workoutService.fetchExercises(query: query, session: session) }
        catch { message = "Exercises could not be loaded. \(friendly(error))"; return [] }
    }

    /// Weight from the most recent set logged for this exercise, shown as a reference/default
    /// when adding the exercise to a workout. `nil` when there is no prior history.
    func lastUsedWeight(exerciseId: String) async -> Double? {
        guard let session = await validWorkoutSession() else { return nil }
        return try? await workoutService.lastWeightForExercise(exerciseId, session: session)
    }

    /// Full set structure (weight + reps per set) from the exercise's most recent previous
    /// workout, offered as a starting-point suggestion in the add-exercise wizard.
    func previousSetStructure(exerciseId: String) async -> [ProgressaSetInput] {
        guard let session = await validWorkoutSession() else { return [] }
        return (try? await workoutService.previousSetStructure(exerciseId, session: session)) ?? []
    }

    func createCustomExercise(name: String, weightType: ProgressaWeightType) async -> ProgressaExerciseLibraryItem? {
        guard let session = await validWorkoutSession() else { return nil }
        do { return try await workoutService.createCustomExercise(name: name, weightType: weightType, session: session) }
        catch { message = "The custom exercise could not be created. \(friendly(error))"; return nil }
    }

    func renameCustomExercise(id: String, name: String) async -> Bool {
        guard let session = await validWorkoutSession() else { return false }
        do { try await workoutService.renameCustomExercise(id: id, name: name, session: session); return true }
        catch { message = "The exercise could not be renamed. \(friendly(error))"; return false }
    }

    func updateCustomExerciseWeightType(id: String, weightType: ProgressaWeightType) async -> Bool {
        guard let session = await validWorkoutSession() else { return false }
        do { try await workoutService.updateCustomExerciseWeightType(id: id, weightType: weightType, session: session); return true }
        catch { message = "The exercise could not be updated. \(friendly(error))"; return false }
    }

    func deleteCustomExercise(id: String) async -> Bool {
        guard let session = await validWorkoutSession() else { return false }
        do { try await workoutService.deleteCustomExercise(id: id, session: session); return true }
        catch { message = "The exercise could not be deleted. \(friendly(error))"; return false }
    }

    @discardableResult
    func addExercise(_ input: ProgressaExerciseInput, workoutId: String) async -> Bool {
        guard let session = await validWorkoutSession(),
              let index = workouts.firstIndex(where: { $0.id == workoutId }) else { return false }
        guard input.sets.allSatisfy(\.isValidForEntry) else { message = "Enter valid set values."; return false }
        do {
            let exercise = try await workoutService.addExercise(
                input, workoutId: workoutId, sortOrder: workouts[index].exercises.count, session: session
            )
            workouts[index].exercises.append(exercise)
            try workoutCache.save(workouts, userId: session.userId)
            return true
        } catch { message = "The exercise could not be added. \(friendly(error))"; return false }
    }

    @discardableResult
    func addSet(_ input: ProgressaSetInput, workoutId: String, blockId: String, quietly: Bool = false) async -> Bool {
        guard let session = await validWorkoutSession(),
              let workoutIndex = workouts.firstIndex(where: { $0.id == workoutId }),
              let blockIndex = workouts[workoutIndex].exercises.firstIndex(where: { $0.id == blockId }) else { return false }
        guard input.isValidForEntry else { message = "Enter valid set values."; return false }
        do {
            let block = workouts[workoutIndex].exercises[blockIndex]
            let set = try await workoutService.addSet(input, workoutId: workoutId, block: block, session: session)
            put(set, workoutId: workoutId, blockId: blockId)
            try? workoutCache.save(workouts, userId: session.userId)
            return true
        } catch {
            // An earlier try did arrive: the set is there already.
            if let id = input.id, case ProgressaClientError.server(409, _) = error {
                await refreshWorkout(id: workoutId)
                return workouts.first { $0.id == workoutId }?.exercises.contains { $0.sets.contains { $0.id == id } } == true
            }
            if !quietly { message = "The set could not be added. \(friendly(error))" }
            return false
        }
    }

    /// By id and not by position: the list can change while a set is being saved.
    private func put(_ set: ProgressaWorkoutSet, workoutId: String, blockId: String) {
        guard let workout = workouts.firstIndex(where: { $0.id == workoutId }),
              let block = workouts[workout].exercises.firstIndex(where: { $0.id == blockId }) else { return }
        if let index = workouts[workout].exercises[block].sets.firstIndex(where: { $0.id == set.id }) {
            workouts[workout].exercises[block].sets[index] = set
        } else {
            workouts[workout].exercises[block].sets.append(set)
        }
    }

    func previousSets(exerciseId: String, before workout: ProgressaWorkout) async -> [ProgressaSetInput]? {
        guard let session = await validWorkoutSession() else { return nil }
        return try? await workoutService.previousSets(exerciseId, before: workout, session: session)
    }

    @discardableResult
    func updateSet(_ input: ProgressaSetInput, workoutId: String, blockId: String, setId: String, quietly: Bool = false) async -> Bool {
        guard let session = await validWorkoutSession(),
              let workoutIndex = workouts.firstIndex(where: { $0.id == workoutId }),
              let block = workouts[workoutIndex].exercises.first(where: { $0.id == blockId }),
              block.sets.contains(where: { $0.id == setId }) else { return false }
        guard input.isValidForEntry else { message = "Enter valid set values."; return false }
        do {
            put(try await workoutService.updateSet(input, setId: setId, session: session), workoutId: workoutId, blockId: blockId)
            try? workoutCache.save(workouts, userId: session.userId)
            return true
        } catch { if !quietly { message = "The set could not be updated. \(friendly(error))" }; return false }
    }

    func deleteSet(workoutId: String, blockId: String, setId: String) async {
        await deleteSet(workoutId: workoutId, blockId: blockId, setId: setId, quietly: false)
    }

    @discardableResult
    func deleteSet(workoutId: String, blockId: String, setId: String, quietly: Bool) async -> Bool {
        guard let session = await validWorkoutSession(),
              let workoutIndex = workouts.firstIndex(where: { $0.id == workoutId }),
              workouts[workoutIndex].exercises.contains(where: { $0.id == blockId }) else { return false }
        do {
            try await workoutService.deleteSet(id: setId, session: session)
            // By id: the list can have changed while the server answered.
            if let workout = workouts.firstIndex(where: { $0.id == workoutId }), let block = workouts[workout].exercises.firstIndex(where: { $0.id == blockId }) {
                workouts[workout].exercises[block].sets.removeAll { $0.id == setId }
            }
            try? workoutCache.save(workouts, userId: session.userId)
            return true
        } catch { if !quietly { message = "The set could not be deleted. \(friendly(error))" }; return false }
    }

    func deleteExercise(workoutId: String, blockId: String) async {
        guard let session = await validWorkoutSession(),
              let workoutIndex = workouts.firstIndex(where: { $0.id == workoutId }) else { return }
        do {
            try await workoutService.deleteExerciseBlock(id: blockId, workoutId: workoutId, session: session)
            workouts[workoutIndex].exercises.removeAll { $0.id == blockId }
            try workoutCache.save(workouts, userId: session.userId)
        } catch { message = "The exercise could not be deleted. \(friendly(error))" }
    }

    func moveExercises(workoutId: String, from source: IndexSet, to destination: Int) async {
        guard let session = await validWorkoutSession(),
              let workoutIndex = workouts.firstIndex(where: { $0.id == workoutId }) else { return }
        let original = workouts[workoutIndex].exercises
        workouts[workoutIndex].exercises.move(fromOffsets: source, toOffset: destination)
        for index in workouts[workoutIndex].exercises.indices { workouts[workoutIndex].exercises[index].sortOrder = index }
        do {
            try await workoutService.reorderExerciseBlocks(
                workoutId: workoutId, orderedBlockIds: workouts[workoutIndex].exercises.map(\.id), session: session
            )
            try workoutCache.save(workouts, userId: session.userId)
        } catch {
            workouts[workoutIndex].exercises = original
            message = "The exercise order could not be saved. \(friendly(error))"
        }
    }

    @discardableResult
    func updateWorkout(id: String, title: String, createdAt: Date) async -> Bool {
        guard let session = await validWorkoutSession() else { return false }
        do {
            var updated = try await workoutService.updateWorkout(id: id, title: title, createdAt: createdAt, session: session)
            updated.exercises = workouts.first(where: { $0.id == id })?.exercises ?? []
            replace(updated)
            try workoutCache.save(workouts, userId: session.userId)
            return true
        } catch { message = "Editing a workout requires a connection. \(error.localizedDescription)"; return false }
    }

    @discardableResult
    func deleteWorkout(id: String) async -> Bool {
        guard let session = await validWorkoutSession() else { return false }
        do {
            try await workoutService.deleteWorkout(id: id, session: session)
            workouts.removeAll { $0.id == id }
            try? workoutCache.save(workouts, userId: session.userId)
            live.workoutDeleted(id: id)
            return true
        } catch { message = "Deleting a workout requires a connection. \(error.localizedDescription)"; return false }
    }

    func handle(url: URL) {
        if url.scheme == "progressa", url.host == "workout", let id = url.pathComponents.dropFirst().first {
            workoutRoute = id
            return
        }
        // The outdoor Live Activity: back to the recording.
        if url.scheme == "progressa", url.host == "record" {
            if live.outdoor.isActive { live.outdoor.isPresented = true }
            return
        }
        if url.scheme == "progressa", url.host == "plans", let id = url.pathComponents.dropFirst().first {
            linkedPlan = LinkedPlan(id: id)
            return
        }
        if url.scheme == "progressa", url.host == "reset-callback" {
            Task { await beginPasswordRecovery(url) }
            return
        }
        guard let request = QuantivitaConnectRequest(url: url) else { return }
        pendingConnect = request
        if session == nil { message = "Sign in first; Quantivita connection will continue afterwards." }
    }

    private func beginPasswordRecovery(_ url: URL) async {
        let fragment = URLComponents(string: "progressa://reset?\(url.fragment ?? "")")
        let values = Dictionary(uniqueKeysWithValues: (fragment?.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        guard values["type"] == "recovery", let access = values["access_token"], let refresh = values["refresh_token"] else {
            message = "This password reset link is invalid or expired."; return
        }
        do {
            let value = try await client.recoverySession(accessToken: access, refreshToken: refresh)
            try sessions.save(value); session = value; isRecoveringPassword = true
        } catch { message = friendly(error) }
    }

    func finishQuantivitaConnect(approved: Bool) async {
        guard let connect = pendingConnect, !isLoading else { return }
        guard approved else {
            returnToQuantivita(connect, query: ["error": "access_denied", "state": connect.state])
            pendingConnect = nil
            return
        }
        guard session != nil else { message = "Sign in to Progressa first."; return }
        isLoading = true
        defer { isLoading = false }
        guard let session = await validWorkoutSession() else { return }
        do {
            let code: String
            do {
                code = try await client.createQuantivitaCode(connect, session: session)
            } catch ProgressaClientError.server(401, _) {
                guard let refreshed = await validWorkoutSession(forceRefresh: true) else { return }
                code = try await client.createQuantivitaCode(connect, session: refreshed)
            }
            returnToQuantivita(connect, query: ["code": code, "state": connect.state])
            pendingConnect = nil
        } catch { message = "Connection failed: \(error.localizedDescription)" }
    }

    private func returnToQuantivita(_ request: QuantivitaConnectRequest, query: [String: String]) {
        var components = URLComponents(url: request.redirectURI, resolvingAgainstBaseURL: false)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        if let url = components.url { openURL(url) }
    }

    private func loadCachedWorkouts(userId: String) {
        guard let cached = workoutCache.load(userId: userId) else { return }
        var seen = Set<String>()
        workouts = cached.workouts.filter { seen.insert($0.id).inserted }.sorted { $0.createdAt > $1.createdAt }
        workoutSyncState = .cached(cached.savedAt)
    }

    private func replace(_ workout: ProgressaWorkout) {
        workouts.removeAll { $0.id == workout.id }
        workouts.append(workout)
        workouts.sort { $0.createdAt > $1.createdAt }
    }

    func correctLoggedBase(_ kg: Double, workout: String, exercise: ProgressaExercise, keepTotal: Bool) async throws {
        guard let session = await validWorkoutSession() else { throw ProgressaClientError.invalidResponse }
        try await client.correctLoggedBase(kg, workout: workout, exercise: exercise, keepTotal: keepTotal, session: session)
        await refreshWorkout(id: workout)
    }

    func exerciseBase(_ id: String) async throws -> Double {
        guard let session = await validWorkoutSession() else { throw ProgressaClientError.invalidResponse }
        return try await client.exerciseBase(id, session: session)
    }

    func setExerciseBase(_ kg: Double, id: String) async throws {
        guard kg.isFinite, kg >= 0, let session = await validWorkoutSession() else { throw ProgressaClientError.invalidResponse }
        try await client.setExerciseBase(kg, id: id, session: session)
    }

    private func validWorkoutSession(forceRefresh: Bool = false) async -> ProgressaSession? {
        guard let current = session else { return nil }
        guard forceRefresh || current.expiresAt.timeIntervalSinceNow < 300 else { return current }
        let task: Task<ProgressaSession, Error>
        if let active = sessionRefreshTask {
            task = active
        } else {
            let created = Task { try await client.refresh(current) }
            sessionRefreshTask = created
            task = created
        }
        do {
            let refreshed = try await task.value
            sessionRefreshTask = nil
            try sessions.save(refreshed)
            session = refreshed
            return refreshed
        } catch {
            sessionRefreshTask = nil
            // Only a refusal ends the sign-in; without a connection it is tried again later.
            if Self.isSignInRefused(error) {
                message = "Your session expired. Sign in again."
                signOut()
            }
            return nil
        }
    }

    private static func isSignInRefused(_ error: Error) -> Bool {
        if case let ProgressaClientError.server(code, _) = error { return [400, 401, 403].contains(code) }
        return false
    }

    private func replaceMeasurement(_ measurement: ProgressaMeasurement) {
        measurements.removeAll { $0.id == measurement.id }
        measurements.append(measurement)
        measurements.sort { $0.measuredAt > $1.measuredAt }
    }

    private func updateProfileState() {
        profileState = profile?.isComplete(appleUser: session?.isAppleUser == true) == true ? .complete : .required
    }

    private func friendly(_ error: Error) -> String {
        if let urlError = error as? URLError {
            return urlError.code == .timedOut
                ? "The request timed out. Check your connection and try again."
                : "Progressa could not reach the server. Check your connection."
        }
        return error.localizedDescription
    }
}
