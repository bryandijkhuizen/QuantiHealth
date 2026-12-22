import Combine
import HealthKit
import VitaskateKit
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

/// Neemt één sessie op: ruwe metingen in een bestand, en een training in Apple Gezondheid.
/// Het bestand gaat voor. Lukt HealthKit niet, dan loopt de opname gewoon door.
@MainActor
final class SessionRecorder: NSObject, ObservableObject {
    enum Phase { case idle, starting, running, paused, saving, finished, recovered }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var live = Engine.Snapshot()
    @Published private(set) var heartRate: Double?
    @Published private(set) var note: String?
    @Published private(set) var finishedURL: URL?
    /// iPhone: de Watch heeft een sessie lopen en schrijft de training (KO-14).
    @Published private(set) var watchIsRecording = false

    private(set) var engine: Engine?
    private let sensors = Sensors()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var mirrored: HKWorkoutSession?
    private var otherDeviceWrites = false
    private var timer: Timer?
    private var stopped: CheckedContinuation<Void, Never>?

    #if os(watchOS)
    static let source = RecordingSource.watch
    #else
    static let source = RecordingSource.iphone
    #endif

    var header: RecordingHeader? { engine?.header }
    var elapsed: Double { header.map { Date().timeIntervalSince($0.start) } ?? 0 }
    var canContinue: Bool { session != nil }
    /// FO-9: korter dan een minuut en nog geen ronde.
    var isShort: Bool { elapsed < 60 && live.laps == 0 }

    override init() {
        super.init()
        #if os(iOS)
        WorkoutSaver.store.workoutSessionMirroringStartHandler = { [weak self] s in
            Task { @MainActor in
                guard let self else { return }
                self.mirrored = s
                s.delegate = self
                self.watchIsRecording = true
                // Neemt de iPhone al op, dan laat hij het schrijven vanaf nu aan de Watch over.
                if self.engine != nil { self.otherDeviceWrites = true }
            }
        }
        #endif
    }

    // MARK: Starten

    func start(sport: Sport, venue: Venue, lapLength: Double, watchWrites: Bool = false) async {
        guard phase == .idle || phase == .finished else { return }
        phase = .starting
        note = nil; finishedURL = nil; heartRate = nil; live = .init()
        otherDeviceWrites = watchWrites || watchIsRecording
        sensors.askPermission()

        if !otherDeviceWrites {
            do {
                try await WorkoutSaver.requestAccess()
                let c = WorkoutSaver.configuration(venue: venue)
                let s = try HKWorkoutSession(healthStore: WorkoutSaver.store, configuration: c)
                attach(s, configuration: c)
            } catch {
                note = "Apple Gezondheid doet niet mee: \(error.localizedDescription)"
            }
        }

        let begin = Date()
        let h = RecordingHeader(start: begin, sport: sport, venue: venue, lapLength: lapLength, source: Self.source, device: Self.device)
        do {
            let e = try Engine(new: h)
            engine = e
            SessionStore.active = e.url
        } catch {
            session?.end(); session = nil; builder = nil
            note = "Starten lukt niet: \(error.localizedDescription)"
            phase = .idle
            return
        }
        run(from: begin)
        if let session, let builder {
            session.startActivity(with: begin)
            do { try await builder.beginCollection(at: begin) } catch { note = "Apple Gezondheid: \(error.localizedDescription)" }
            #if os(watchOS)
            // Laat de iPhone weten dat de Watch opneemt. Zonder iPhone in de buurt gaan we gewoon door (WA-2).
            Task { try? await session.startMirroringToCompanionDevice() }
            #endif
        }
        phase = .running
    }

    private func attach(_ s: HKWorkoutSession, configuration c: HKWorkoutConfiguration) {
        let b = s.associatedWorkoutBuilder()
        let source = HKLiveWorkoutDataSource(healthStore: WorkoutSaver.store, workoutConfiguration: c)
        // Buiten verzamelt het systeem zelf schaatsafstand. Uitzetten, anders telt het dubbel (KO-18).
        source.disableCollection(for: WorkoutSaver.distance)
        b.dataSource = source
        s.delegate = self
        b.delegate = self
        session = s
        builder = b
    }

    private func run(from begin: Date) {
        guard let engine else { return }
        engine.onLap = { _ in Task { @MainActor in Self.tap() } }
        // Op de iPhone houdt alleen locatie de app wakker met het scherm uit: de achtergrondmodus voor
        // trainingen bestaat daar niet. In de hal vragen we daarom een grove plek, die we verder niet gebruiken.
        let indoor = engine.header.venue == .indoor
        let keepAwake = Self.source == .iphone
        sensors.begin(start: begin, useLocation: !indoor || keepAwake, coarse: indoor) { engine.add($0) }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
    }

    private func refresh() {
        guard let engine else { return }
        live = engine.snapshot()
        if let e = live.writeError { note = "Opslaan op het toestel lukt niet: \(e)" }
        else if let p = sensors.problem { note = p }
    }

    // MARK: Tijdens het rijden

    func markLine() {
        engine?.add(.marker(elapsed))
        Self.tap()
        refresh()
    }

    func togglePause() {
        if phase == .running {
            session?.pause()
            engine?.add(.pause(elapsed))
            phase = .paused
        } else if phase == .paused {
            session?.resume()
            engine?.add(.resume(elapsed))
            phase = .running
        }
    }

    // MARK: Stoppen

    func finish(at time: Double? = nil) async {
        guard let engine, phase != .saving else { return }
        let end = time ?? elapsed
        phase = .saving
        stopSensors()
        let plan = engine.close(at: end)
        let id = engine.header.id

        if otherDeviceWrites {
            SessionStore.setHealth(.otherDevice, for: id)
            session?.end()
            builder?.discardWorkout()
        } else {
            SessionStore.setHealth(.saving, for: id)
            do {
                if let session, let builder {
                    await stop(session, at: plan.end)
                    do {
                        try await WorkoutSaver.finish(builder, plan: plan)
                    } catch {
                        // De lopende training is niet meer bruikbaar. Bouw hem opnieuw uit het bestand.
                        builder.discardWorkout()
                        try await WorkoutSaver.saveAgain(plan)
                    }
                    session.end()
                } else {
                    try await WorkoutSaver.saveAgain(plan)
                }
                SessionStore.setHealth(.saved, for: id)
            } catch {
                session?.end()
                SessionStore.setHealth(.failed, for: id)
                note = error.localizedDescription
            }
        }
        done(url: engine.url)
        #if os(watchOS)
        WatchLink.shared.send(engine.url)
        #endif
    }

    /// Gooit de sessie weg (FO-9). Hartslag en energie die het systeem al vastlegde blijven in Gezondheid.
    func discard() async {
        guard let engine else { return }
        phase = .saving
        stopSensors()
        _ = engine.close(at: elapsed)
        session?.end()
        builder?.discardWorkout()
        do { try SessionStore.delete(engine.url) } catch { note = error.localizedDescription }
        done(url: nil)
        phase = .idle
    }

    private func stop(_ s: HKWorkoutSession, at date: Date) async {
        guard s.state == .running || s.state == .paused else { return }
        await withCheckedContinuation { c in
            stopped = c
            s.stopActivity(with: date)
            // Komt er geen antwoord, wacht dan niet eeuwig: het bestand is al bewaard.
            Task { try? await Task.sleep(for: .seconds(5)); self.resumeStopped() }
        }
    }
    private func resumeStopped() { stopped?.resume(); stopped = nil }

    private func stopSensors() {
        timer?.invalidate(); timer = nil
        sensors.stop()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }

    private func done(url: URL?) {
        if let engine { live = engine.snapshot() }
        engine = nil; session = nil; builder = nil
        SessionStore.active = nil
        finishedURL = url
        phase = .finished
    }

    func reset() { if phase == .finished { phase = .idle } }

    // MARK: Herstellen (FO-10)

    func recoverIfNeeded() async {
        guard phase == .idle, let url = SessionStore.active else { return }
        do {
            engine = try Engine(continuing: url)
        } catch {
            SessionStore.active = nil
            return
        }
        guard let engine else { return }
        if HKHealthStore.isHealthDataAvailable(), let s = try? await WorkoutSaver.store.recoverActiveWorkoutSession(),
           s.state == .running || s.state == .paused {
            attach(s, configuration: WorkoutSaver.configuration(venue: engine.header.venue))
        }
        live = engine.snapshot()
        phase = .recovered
    }

    func continueRecovered() {
        guard phase == .recovered, let engine else { return }
        run(from: engine.header.start)
        phase = engine.isPaused ? .paused : .running
    }

    /// Bewaart tot de laatste meting, niet tot nu.
    func saveRecovered() async {
        guard let engine else { return }
        await finish(at: engine.lastTime)
    }

    // MARK: Hulp

    private static func tap() {
        // IN-1: de tik is uit te zetten.
        guard UserDefaults.standard.object(forKey: "tapOnWrist") as? Bool ?? true else { return }
        #if os(watchOS)
        WKInterfaceDevice.current().play(.success)
        #else
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    private static var device: String {
        #if os(watchOS)
        WKInterfaceDevice.current().model + " watchOS " + WKInterfaceDevice.current().systemVersion
        #else
        UIDevice.current.model + " iOS " + UIDevice.current.systemVersion
        #endif
    }
}

extension SessionRecorder: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState,
                                    from: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            if s === mirrored {
                if to == .ended || to == .stopped { mirrored = nil; watchIsRecording = false }
                return
            }
            guard s === session else { return }
            if to == .stopped || to == .ended { resumeStopped() }
            // Een andere app begon een training en het systeem stopte de onze (KO-10).
            if to == .ended, phase == .running || phase == .paused {
                note = "Een andere training nam het over. Je sessie tot nu toe is bewaard."
                await finish()
            }
        }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            guard s === session else { return }
            note = "Apple Gezondheid: \(error.localizedDescription)"
        }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in if s === mirrored { mirrored = nil; watchIsRecording = false } }
    }
}

extension SessionRecorder: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ b: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        guard types.contains(HKQuantityType(.heartRate)),
              let q = b.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity() else { return }
        let bpm = q.doubleValue(for: .count().unitDivided(by: .minute()))
        Task { @MainActor in
            guard b === builder else { return }
            heartRate = bpm
            if phase == .running || phase == .paused { engine?.add(.heart(t: elapsed, bpm: bpm)) }
        }
    }
    nonisolated func workoutBuilderDidCollectEvent(_ b: HKLiveWorkoutBuilder) {}
}
