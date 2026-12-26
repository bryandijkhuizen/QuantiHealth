import SwiftUI
import AVFoundation
import CoreLocation
import CoreMotion
import HealthKit
import WatchConnectivity
import VitaskateKit
import VitaskateUI
import ScreensA
import ScreensB
import ScreensC

@main
struct VitaskateApp: App {
    @StateObject private var recorder = SessionRecorder()
    @StateObject private var link = WatchLink.shared
    @StateObject private var library = Library()
    @StateObject private var account = Account()
    @StateObject private var strava = Strava()
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = 0

    init() { VSFont.register() }

    var body: some Scene {
        WindowGroup {
            Fit { RootView() }
                .environmentObject(recorder).environmentObject(link).environmentObject(library).environmentObject(account).environmentObject(strava)
                .preferredColorScheme(appearance == 1 ? .light : (appearance == 2 ? .dark : nil))
                .task {
                    link.activate()
                    await recorder.recoverIfNeeded()
                    await library.reload()
                    // KO-27: wat eerder niet in Apple Gezondheid kwam, proberen we opnieuw. Nooit dubbel (KO-24).
                    for s in library.sessions where !s.isCopy && SessionStore.health(s.id) == .failed { try? await HealthRetry.save(s.url) }
                    await account.sync(library)
                    account.listen(library, active: phase == .active)
                    await strava.sendNew(library)
                }
                // PR-9: met een account gaan nieuwe sessies vanzelf mee, zodra de app weer in beeld is of er een sessie bij komt.
                .onChange(of: phase) { _, now in
                    if now == .active { Task { await account.sync(library); await strava.sendNew(library) } }
                    // PR-13: alleen live zolang de app in beeld is.
                    account.listen(library, active: now == .active)
                }
                .onChange(of: account.signedIn) { _, _ in account.listen(library, active: phase == .active) }
                .onChange(of: library.sessions) { _, _ in Task { await account.sync(library, force: true) } }
        }
    }
}

/// Het ontwerp is 390 punten breed. Op een smaller scherm tekenen we op 390 en verkleinen we het geheel.
struct Fit<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { g in
            let k = min(1, g.size.width / 390)
            content
                .frame(width: g.size.width / k, height: g.size.height / k)
                .scaleEffect(k, anchor: .topLeading)
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .background(Tok.ground)
    }
}

enum Route: Hashable {
    case setup, settings, gear, estimate, noLocation, noMotion, profile, editProfile
    case lapLine(UUID?)
    case session(UUID), fix(UUID), share(UUID), healthFail(UUID)
}

/// Wat er gestart moet worden zodra de toestemmingen in orde zijn.
struct StartRequest: Equatable {
    var sport: Sport, venue: Venue, lapLength: Double, place: String?
    var watch = false, manual = false
}

struct RootView: View {
    @EnvironmentObject private var recorder: SessionRecorder
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var strava: Strava
    @State private var tab = NavTab.skate
    @State private var path: [Route] = []
    @State private var filter = 0
    @State private var pending: StartRequest?
    @State private var manual = false
    @State private var confirmShort = false
    /// Welkom was al doorlopen toen de app startte: iemand die bijwerkt, geen eerste start.
    @State private var welcomedAtLaunch = UserDefaults.standard.bool(forKey: "welcomed")
    @State private var whatsNew: WhatsNewRelease?

    var body: some View {
        // Eigen stapel: het bovenste scherm van `path`, anders het gekozen hoofdscherm.
        ZStack {
            if let top = path.last {
                destination(top).id(top).transition(.move(edge: .trailing)).zIndex(1)
            } else {
                tabScreen
            }
        }
        .animation(.easeOut(duration: 0.22), value: path)
        // Vegen vanaf de linkerrand gaat een scherm terug, zoals overal in iOS.
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { if $0.startLocation.x < 28 && $0.translation.width > 70 { back() } })
        .fullScreenCover(isPresented: .constant(!library.welcomed)) { Fit { WelcomeFlow() } }
        .fullScreenCover(isPresented: .constant(library.welcomed && isLive)) { Fit { live } }
        // Eén keer na een update: wat er nieuw is. Even wachten, een scherm dat tijdens het wisselen wordt gevraagd valt weg.
        .task(id: library.welcomed && !isLive) {
            guard library.welcomed, !isLive, whatsNew == nil else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-whatsNewPreview") { whatsNew = WhatsNewCatalog.releases.first; return }
            #endif
            whatsNew = WhatsNewStore().pendingRelease(isReturningUser: welcomedAtLaunch)
        }
        .sheet(isPresented: Binding(get: { whatsNew != nil }, set: { if !$0 { closeWhatsNew() } })) {
            if let r = whatsNew {
                Fit {
                    WhatsNewScreen({
                        var m = WhatsNewModel()
                        m.version = r.version
                        m.items = r.items.map { .init(icon: $0.icon, title: $0.title, detail: $0.detail) }
                        return m
                    }(), done: closeWhatsNew)
                }
            }
        }
        .onChange(of: recorder.phase) { _, phase in
            guard phase == .finished else { return }
            let url = recorder.finishedURL
            Task {
                await library.reload()
                recorder.reset()
                manual = false
                guard let s = library.sessions.first(where: { $0.url.lastPathComponent == url?.lastPathComponent }) else { return }
                path = SessionStore.health(s.id) == .failed ? [.session(s.id), .healthFail(s.id)] : [.session(s.id)]
                await strava.sendNew(library)
            }
        }
    }

    private var isLive: Bool {
        switch recorder.phase {
        case .starting, .running, .paused, .saving, .recovered: true
        case .idle, .finished: false
        }
    }

    private func closeWhatsNew() { WhatsNewStore().markSeen(); whatsNew = nil }

    private func go(_ t: NavTab) { if t == .start { path.append(.setup) } else { tab = t } }
    private func back() { if !path.isEmpty { path.removeLast() } }

    // MARK: Starten

    func request(_ r: StartRequest) {
        if r.venue != .indoor {
            let status = CLLocationManager().authorizationStatus
            if status == .denied || status == .restricted { pending = r; path.append(.noLocation); return }
        }
        if r.venue != .tour, !r.manual, !CMMotionManager().isDeviceMotionAvailable { pending = r; path.append(.noMotion); return }
        begin(r)
    }

    private func begin(_ r: StartRequest) {
        pending = nil
        manual = r.manual
        path = []
        WatchLink.shared.propose(sport: r.sport, venue: r.venue, lapLength: r.lapLength, place: r.place)
        Task {
            if r.watch {
                // De Watch-app openen; die neemt op en bewaart de training. De iPhone meet mee als reserve.
                try? await WorkoutSaver.store.startWatchApp(toHandle: WorkoutSaver.configuration(venue: r.venue))
            }
            await recorder.start(sport: r.sport, venue: r.venue, lapLength: r.lapLength, watchWrites: r.watch)
            if let id = recorder.header?.id, let place = r.place { library.setRinkName(place, for: id) }
        }
    }

    private func quickStart() {
        if library.sport == .inline { request(.init(sport: .inline, venue: .tour, lapLength: 400, place: nil)) }
        else if let r = library.rink(for: .ice) {
            request(.init(sport: .ice, venue: r.indoor ? .indoor : .outdoor, lapLength: r.length, place: r.name))
        } else { path.append(.lapLine(nil)) }
    }

    // MARK: De vier hoofdschermen

    @ViewBuilder private var tabScreen: some View {
        switch tab {
        case .skate, .start:
            if library.sessions.isEmpty && library.rinks.isEmpty {
                var m = EmptyMainModel(), on = EmptyMainActions()
                let _ = { m.date = Show.today(); m.sport = library.sport == .ice ? 0 : 1
                    on.pickSport = { library.sport = $0 == 0 ? .ice : .inline }
                    on.startLaps = { path.append(.lapLine(nil)) }
                    on.startTour = { request(.init(sport: library.sport, venue: .tour, lapLength: 400, place: nil)) }
                    on.setUpRink = { path.append(.lapLine(nil)) }; on.settings = { path.append(.settings) }; on.nav = go }()
                EmptyMainScreen(m, on: on)
            } else {
                var on = MainActions()
                let _ = { on.gear = { path.append(.gear) }; on.settings = { path.append(.settings) }
                    on.pickSport = { library.sport = $0 == 0 ? .ice : .inline }
                    on.place = { library.sport == .ice ? (library.rinks.isEmpty ? path.append(.lapLine(nil)) : (tab = .rinks)) : path.append(.setup) }
                    on.start = quickStart; on.setup = { path.append(.setup) }
                    on.last = { if let s = library.sessions.first(where: { $0.sport == library.sport }) { path.append(.session(s.id)) } }
                    on.nav = go }()
                MainScreen(library.mainModel(), on: on)
            }
        case .sessions:
            if library.sessions.isEmpty {
                var on = EmptySessionsActions()
                let _ = { on.start = { path.append(.setup) }; on.nav = go }()
                EmptySessionsScreen(.sample, on: on)
            } else {
                let (m, index) = library.sessionsModel(filter: filter)
                var on = SessionsActions()
                let _ = { on.pickFilter = { filter = $0 }; on.open = { g, i in path.append(.session(index[g][i].id)) }; on.nav = go }()
                SessionsScreen(m, on: on)
            }
        case .progress:
            if let m = library.progressModel() {
                var on = ProgressActions()
                let _ = { on.pickSport = { library.sport = $0 == 0 ? .ice : .inline }; on.nav = go }()
                ProgressScreen(m, on: on)
            } else {
                var on = EmptyProgressActions()
                let _ = { on.start = { path.append(.setup) }; on.nav = go }()
                EmptyProgressScreen(library.emptyProgressModel(), on: on)
            }
        case .rinks:
            if library.rinks.isEmpty {
                var on = EmptyRinksActions()
                let _ = { on.add = { path.append(.lapLine(nil)) }; on.nav = go }()
                EmptyRinksScreen(.sample, on: on)
            } else {
                var on = RinksActions()
                let _ = { on.add = { path.append(.lapLine(nil)) }; on.rink = { path.append(.lapLine(library.rinks[$0].id)) }; on.nav = go }()
                RinksScreen(library.rinksModel(), on: on)
            }
        }
    }

    // MARK: De schermen erachter

    @ViewBuilder private func destination(_ r: Route) -> some View {
        switch r {
        case .setup: SetupFlow(close: back, start: request)
        case .settings: SettingsFlow(back: back, open: { path.append($0) }, rinks: { path = []; tab = .rinks })
        case .profile: ProfileFlow(back: back, open: { path.append($0) })
        case .editProfile: ProfileEditFlow(back: back)
        case .gear:
            var m = GearModel(), on = GearActions()
            let _ = { m.skates = []; on.back = back }()
            GearScreen(m, on: on)
        case .estimate:
            var on = EstimateActions()
            let _ = { on.back = back; on.done = back }()
            EstimateScreen(.sample, on: on)
        case .noLocation:
            var on = NoLocationActions()
            let _ = { on.back = back; on.openSettings = openSettings
                on.timeOnly = { if var p = pending { p.venue = .indoor; p.manual = true; begin(p) } } }()
            NoLocationScreen(.sample, on: on)
        case .noMotion:
            var on = NoMotionActions()
            let _ = { on.back = back; on.openSettings = openSettings
                on.countMyself = { if var p = pending { p.manual = true; begin(p) } } }()
            NoMotionScreen(.sample, on: on)
        case .lapLine(let id): RinkFlow(id: id, back: back, check: { rink in
                request(.init(sport: rink.sport, venue: rink.indoor ? .indoor : .outdoor, lapLength: rink.length, place: rink.name)) })
        case .session(let id): SessionFlow(id: id, back: back, open: { path.append($0) })
        case .fix(let id): FixFlow(id: id, back: back)
        case .share(let id): ShareFlow(id: id, back: back)
        case .healthFail(let id): HealthFailFlow(id: id, back: back)
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    // MARK: Tijdens het rijden

    @ViewBuilder private var live: some View {
        if recorder.phase == .recovered {
            RecoveredFlow()
        } else if confirmShort {
            var m = ShortSessionModel(), on = ShortSessionActions()
            let _ = { m.text = L("You recorded %@ seconds and no full lap. Maybe you tapped by accident.", "\(Int(recorder.elapsed))")
                m.stats = [StatB("Time", Show.clock(recorder.elapsed)), StatB("Distance", Show.km(recorder.live.distance), "km")]
                on.goOn = { confirmShort = false }
                on.keep = { confirmShort = false; Task { await recorder.finish() } }
                on.delete = { confirmShort = false; Task { await recorder.discard() } } }()
            ShortSessionScreen(m, on: on)
        } else {
            LiveFlow(manual: manual) {
                let counted = UserDefaults.standard.integer(forKey: "manual." + (recorder.header?.id.uuidString ?? ""))
                if recorder.isShort && counted == 0 { confirmShort = true } else { Task { await recorder.finish() } }
            }
        }
    }
}

// MARK: - Welkom

struct WelcomeFlow: View {
    @EnvironmentObject private var library: Library
    @State private var location = CLLocationManager()
    @State private var tick = 0

    var body: some View {
        var m = WelcomeModel(), on = WelcomeActions()
        let _ = { _ = tick
            let status = location.authorizationStatus
            m.motion = CMMotionManager().isDeviceMotionAvailable
            m.location = status == .authorizedWhenInUse || status == .authorizedAlways
            m.health = WorkoutSaver.store.authorizationStatus(for: .workoutType()) == .sharingAuthorized
            m.watch = WCSession.isSupported() && WCSession.default.isPaired
            on.location = { location.requestWhenInUseAuthorization(); refreshSoon() }
            on.health = { Task { try? await WorkoutSaver.requestAccess(); tick += 1 } }
            on.motion = { tick += 1 }; on.watch = { tick += 1 }
            on.next = { library.welcomed = true } }()
        WelcomeScreen(m, on: on)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in tick += 1 }
    }

    private func refreshSoon() { Task { try? await Task.sleep(for: .seconds(1)); tick += 1 } }
}

// MARK: - Nieuwe sessie

struct SetupFlow: View {
    @EnvironmentObject private var library: Library
    var close: () -> Void
    var start: (StartRequest) -> Void
    @State private var kind: Int?
    @AppStorage("device") private var device = 1
    @AppStorage("speakTimes") private var voice = true

    var body: some View {
        // ST-3: skeeler staat standaard op lang stuk, ijs op rondjes.
        let chosen = kind ?? (library.sport == .ice ? 0 : 1)
        let rink = library.rink(for: library.sport)
        var m = SetupModel(), on = SetupActions()
        let _ = { m.sport = library.sport == .ice ? 0 : 1
            // Vaste afstand en intervallen komen na de eerste versie (hoofdstuk 14, stap 6).
            m.kinds = Array(m.kinds.prefix(2))
            m.kind = chosen
            m.stepLabel = chosen == 0 ? L("Rink") : L("Split every")
            m.stepValue = chosen == 0 ? L("%@ m", Show.meters(length)) : L("%@ km", "5")
            m.stepNote = chosen == 0 ? (rink.map { L("%@. Change the length here for a different rink.", $0.name) } ?? L("The length of one lap. From 50 m, in steps of 10 m."))
                                     : L("You see and hear your time after every 5 km.")
            m.device = device; m.voice = voice
            if device == 1 { m.deviceNote = L("Laps from the iPhone in your pocket. No heart rate without a Watch.") }
            on.close = close
            on.pickSport = { library.sport = $0 == 0 ? .ice : .inline; kind = nil; custom = nil }
            on.pickKind = { kind = $0 }
            on.less = { if chosen == 0 { custom = max(50, length - 10) } }
            on.more = { if chosen == 0 { custom = length + 10 } }
            on.pickDevice = { device = $0 }
            on.toggleVoice = { voice.toggle() }
            on.start = {
                if chosen == 1 { start(.init(sport: library.sport, venue: .tour, lapLength: 400, place: nil, watch: device == 0)) }
                else { start(.init(sport: library.sport, venue: (rink?.indoor ?? (library.sport == .ice)) ? .indoor : .outdoor, lapLength: length,
                                   place: custom == nil ? rink?.name : nil, watch: device == 0)) }
            } }()
        SetupScreen(m, on: on)
    }

    @State private var custom: Double?
    private var length: Double { custom ?? library.rink(for: library.sport)?.length ?? 400 }
}

// MARK: - Baan

struct RinkFlow: View {
    @EnvironmentObject private var library: Library
    var id: UUID?
    var back: () -> Void
    var check: (Rink) -> Void
    @State private var rink = Rink(name: "", length: 400, indoor: true, sport: .ice)
    @State private var position = 0.0
    @State private var locator = Locator()

    var body: some View {
        var m = LapLineModel(), on = LapLineActions()
        let _ = { m.position = position; m.length = Show.meters(rink.length); m.outdoor = !rink.indoor
            on.back = { save(); back() }
            on.move = { position = $0 }
            on.here = { locator.ask { rink.latitude = $0.latitude; rink.longitude = $0.longitude; position = 0 } }
            on.shorter = { rink.length = max(50, rink.length - 10) }     // BA-3
            on.longer = { rink.length += 10 }
            on.pickType = { rink.indoor = $0 == 0 }
            // Alleen voor de getekende baan op Strava, dus alleen met Strava en voor een overdekte baan.
            if Strava.isAvailable, rink.indoor {
                let c = rink.course ?? 90
                let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
                m.course = "\(Int(c))° " + L("compass." + names[Int((c / 45).rounded()) % 8])
                on.turnLeft = { rink.course = (c + 350).truncatingRemainder(dividingBy: 360) }
                on.turnRight = { rink.course = (c + 10).truncatingRemainder(dividingBy: 360) }
            }
            on.check = { check(save()) } }()
        LapLineScreen(m, on: on)
            .onAppear {
                if let id, let r = library.rinks.first(where: { $0.id == id }) { rink = r } else { rink.sport = library.sport; rink.indoor = library.sport == .ice }
            }
    }

    @discardableResult private func save() -> Rink {
        var r = rink
        if r.name.isEmpty {
            let n = library.rinks.count + 1
            r.name = L("Rink %@", "\(n)")
        }
        if let i = library.rinks.firstIndex(where: { $0.id == r.id }) { library.rinks[i] = r } else { library.rinks.append(r) }
        library.selectedRink[r.sport.rawValue] = r.id
        WatchLink.shared.propose(sport: r.sport, venue: r.indoor ? .indoor : .outdoor, lapLength: r.length, place: r.name)
        rink = r
        if r.name.hasPrefix(L("Rink %@", "").trimmingCharacters(in: .whitespaces)), let lat = r.latitude, let lon = r.longitude {
            // Een naam uit de plek, als die er is.
            let library = library
            Task {
                let marks = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon))
                if let name = marks?.first?.name ?? marks?.first?.locality, let i = library.rinks.firstIndex(where: { $0.id == r.id }) {
                    library.rinks[i].name = name
                }
            }
        }
        return r
    }
}

/// Eén keer de plek opvragen.
final class Locator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var done: ((CLLocationCoordinate2D) -> Void)?
    func ask(_ done: @escaping (CLLocationCoordinate2D) -> Void) {
        self.done = done
        manager.delegate = self
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.requestLocation()
    }
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        if let c = l.last?.coordinate { done?(c); done = nil }
    }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

// MARK: - Rijden

struct LiveFlow: View {
    @EnvironmentObject private var recorder: SessionRecorder
    @EnvironmentObject private var library: Library
    var manual: Bool
    var end: () -> Void
    @AppStorage("speakTimes") private var voice = true
    @State private var taps = 0
    @State private var speech = AVSpeechSynthesizer()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in screen }
            .onChange(of: recorder.live.laps) { old, new in
                guard voice, new > old, let last = recorder.live.lastLap else { return }
                let u = AVSpeechUtterance(string: Show.lap(last))
                u.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier)
                speech.speak(u)
            }
    }

    @ViewBuilder private var screen: some View {
        let h = recorder.header, live = recorder.live, elapsed = recorder.elapsed
        let place = h.flatMap { library.rinkName($0.id) } ?? ""
        let paused = recorder.phase == .paused
        let heart = recorder.heartRate.map { "\(Int($0))" } ?? "–"
        if h?.venue == .tour {
            let silent = elapsed - (live.lastLocation ?? 0)
            let average = elapsed > 0 ? Show.speed(live.distance / elapsed) : "–"
            if silent > 20 && elapsed > 20 {
                var m = GpsLostModel(), on = GpsLostActions()
                let _ = { m.title = L("No GPS for %@ seconds", "\(Int(silent))")
                    m.distance = Show.km(live.distance); m.time = Show.clock(elapsed); m.average = average; m.paused = paused
                    on.pause = recorder.togglePause; on.end = end }()
                GpsLostScreen(m, on: on)
            } else {
                var m = LiveTourModel(), on = LiveTourActions()
                let _ = { m.place = h?.sport == .ice ? L("Long stretch, ice") : L("Long stretch, inline"); m.wind = ""
                    m.speed = live.speed.map(Show.speed) ?? "–"; m.distance = Show.km(live.distance); m.time = Show.clock(elapsed)
                    m.average = average; m.paused = paused
                    let next = (live.distance / 5000).rounded(.down) * 5 + 5
                    m.prompt = .split(title: L("Next split at %@ km", Show.meters(next)), note: L("You see and hear your time after every 5 km."))
                    on.pause = recorder.togglePause; on.end = end }()
                LiveTourScreen(m, on: on)
            }
        } else if manual {
            var m = ManualLapsModel(), on = ManualLapsActions()
            let _ = { m.time = Show.clock(elapsed); m.laps = "\(taps)"
                on.tap = { taps += 1; recorder.markLine() }
                on.undo = { taps = max(0, taps - 1) }
                on.end = { UserDefaults.standard.set(taps, forKey: "manual." + (h?.id.uuidString ?? "")); end() } }()
            ManualLapsScreen(m, on: on)
        } else {
            let length = h?.lapLength ?? 400
            let now = elapsed - (live.lapStart ?? 0)
            let lapTime = live.laps > 0 ? (live.lapStart ?? elapsed) / Double(live.laps) : nil
            var m = LiveLapsModel(), on = LiveLapsActions()
            let _ = { m.place = place.isEmpty ? L("%@ m rink", Show.meters(length)) : place
                m.watch = recorder.watchIsRecording ? L("Watch connected") : ""
                m.lap = "\(live.laps + 1)"; m.now = Show.lap(max(0, now))
                m.progress = lapTime.map { min(1, max(0, now / $0)) } ?? 0
                m.last = live.lastLap.map(Show.lap) ?? "–"
                if let a = live.lastLap, let b = live.previousLap {
                    m.delta = (a >= b ? "+" : "−") + L("%@ s", Show.one(abs(a - b)))
                    m.deltaNote = a >= b ? L("slower than before") : L("faster than before")
                } else { m.delta = ""; m.deltaNote = "" }
                m.time = Show.clock(elapsed); m.km = Show.km(Double(live.laps) * length)
                m.average = lapTime.map(Show.lap) ?? "–"; m.heartRate = heart; m.paused = paused
                on.addLap = recorder.markLine; on.pause = recorder.togglePause; on.end = end }()
            LiveLapsScreen(m, on: on)
        }
    }
}

struct RecoveredFlow: View {
    @EnvironmentObject private var recorder: SessionRecorder
    @EnvironmentObject private var library: Library
    var body: some View {
        var m = RecoveredModel(), on = RecoveredActions()
        let _ = {
            let h = recorder.header, last = recorder.engine?.lastTime ?? 0
            m.stoppedAt = h.map { Show.time($0.start.addingTimeInterval(last)) } ?? ""
            m.startedAt = h.map { Show.time($0.start) } ?? ""
            m.place = h.flatMap { library.rinkName($0.id) } ?? L("Your session")
            m.stats = h?.venue == .tour
                ? [StatB("Distance", Show.km(recorder.live.distance), "km"), StatB("Time", Show.clock(last))]
                : [StatB("Laps", "\(recorder.live.laps)"), StatB("Distance", Show.km(Double(recorder.live.laps) * (h?.lapLength ?? 400)), "km"), StatB("Time", Show.clock(last))]
            on.goOn = recorder.continueRecovered
            on.saveAndStop = { Task { await recorder.saveRecovered() } }
            on.delete = { Task { await recorder.discard() } } }()
        RecoveredScreen(m, on: on)
    }
}

// MARK: - Terugkijken

struct SessionFlow: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var strava: Strava
    var id: UUID
    var back: () -> Void
    var open: (Route) -> Void
    @State private var selected: Int?
    @State private var manual: Int?
    @State private var audit = false

    var body: some View {
        if let s = library.sessions.first(where: { $0.id == id }) {
            Group {
                if s.isTour {
                    var on = TourSummaryActions()
                    var m = library.tourModel(s)
                    let _ = { on.back = back; on.share = { open(.share(id)) }
                        m.strava = strava.row(s); on.strava = { strava.tap(s, library) } }()
                    TourSummaryScreen(m, on: on)
                } else if s.laps.isEmpty {
                    // FO-8: geen rondes gevonden. Zelf het aantal opgeven, of alleen de tijd bewaren.
                    let n = manual ?? max(UserDefaults.standard.integer(forKey: "manual." + id.uuidString), Int((s.duration / 45).rounded()))
                    var m = NoLapsModel(), on = NoLapsActions()
                    let _ = { m.time = Show.clock(s.duration); m.laps = n; m.km = Show.km(Double(n) * s.lapLength)
                        m.average = n > 0 ? Show.lap(s.duration / Double(n)) : "–"
                        on.back = back; on.less = { manual = max(1, n - 1) }; on.more = { manual = n + 1 }
                        on.saveLaps = { library.setManualLaps(n, for: id) }; on.saveTimeOnly = back }()
                    NoLapsScreen(m, on: on)
                } else {
                    var on = SummaryActions()
                    var m = library.summaryModel(s, selected: selected)
                    let _ = { on.back = back; on.share = { open(.share(id)) }; on.estimate = { open(.estimate) }
                        on.pickLap = { selected = $0 }; on.checkLaps = { open(.fix(id)) }
                        m.strava = strava.row(s); on.strava = { strava.tap(s, library) } }()
                    SummaryScreen(m, on: on)
                }
            }
            // Voor de tests van hoofdstuk 11: twee seconden ingedrukt houden toont wat er in Apple Gezondheid staat.
            .onLongPressGesture(minimumDuration: 2) { audit = true }
            .sheet(isPresented: $audit) {
                if let h = try? RecordingFile.readHeader(s.url) { List { HealthAuditSection(header: h, duration: s.duration) } }
            }
        } else {
            Color.clear.onAppear(perform: back)
        }
    }
}

struct FixFlow: View {
    @EnvironmentObject private var library: Library
    var id: UUID
    var back: () -> Void
    var body: some View {
        if let s = library.sessions.first(where: { $0.id == id }) {
            let (m, open) = library.fixModel(s)
            var on = FixLapsActions()
            let _ = { on.back = back; on.done = back
                on.split = { if let open { library.split(id, lap: open) } }
                on.keep = { if let open { library.keep(id, lap: open) } } }()
            FixLapsScreen(m, on: on)
        }
    }
}

struct ShareFlow: View {
    @EnvironmentObject private var library: Library
    var id: UUID
    var back: () -> Void
    @State private var kind = 0
    @State private var item: ShareText?

    struct ShareText: Identifiable { let id = UUID(); let text: String }

    var body: some View {
        if let s = library.sessions.first(where: { $0.id == id }) {
            var m = ShareModel(), on = ShareActions()
            let _ = { m.place = library.place(s); m.kind = kind
                m.count = s.isTour ? Show.km(s.distance) : "\(s.laps.count)"; m.countName = s.isTour ? "km" : L("laps")
                m.stats = [StatB("Distance", Show.km(s.distance), "km"), StatB("Time", Show.clock(s.duration))]
                    + (s.bestLap.map { [StatB("Best lap", Show.lap($0), "s")] } ?? [])
                on.back = back; on.pickKind = { kind = $0 }
                on.share = { item = ShareText(text: text(s)) }; on.savePhoto = { item = ShareText(text: text(s)) } }()
            ShareScreen(m, on: on).sheet(item: $item) { Activity(items: [$0.text]) }
        }
    }

    private func text(_ s: SessionSummary) -> String {
        var lines = ["Vitaskate, \(library.place(s)), \(Show.day(s.start))", "\(Show.km(s.distance)) km, \(Show.clock(s.duration))"]
        lines += s.lapTimes.enumerated().map { "\($0.offset + 1)\t\(Show.lap($0.element))" }
        return lines.joined(separator: "\n")
    }
}

struct Activity: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

struct HealthFailFlow: View {
    @EnvironmentObject private var library: Library
    var id: UUID
    var back: () -> Void
    @State private var saved = false
    var body: some View {
        var m = HealthFailModel(), on = HealthFailActions()
        let _ = { m.saved = saved; on.back = back; on.done = back
            on.retry = {
                guard let s = library.sessions.first(where: { $0.id == id }) else { return }
                Task { try? await HealthRetry.save(s.url); saved = SessionStore.health(id) == .saved }
            }
            on.checkPermission = { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } } }()
        HealthFailScreen(m, on: on)
    }
}

// MARK: - Instellingen

struct SettingsFlow: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var account: Account
    @EnvironmentObject private var strava: Strava
    var back: () -> Void
    var open: (Route) -> Void
    var rinks: () -> Void
    @State private var leaveStrava = false
    @AppStorage("speakTimes") private var speak = true
    @AppStorage("tapOnWrist") private var tap = true
    @AppStorage("hideRouteEnds") private var hide = true
    @AppStorage("appearance") private var appearance = 0
    @State private var confirming = false
    @State private var export: ShareFlow.ShareText?

    var body: some View {
        var m = SettingsModel(), on = SettingsActions()
        let _ = {
            let status = CLLocationManager().authorizationStatus
            m.speakTimes = speak; m.tapOnWrist = tap; m.hideRouteEnds = hide; m.appearance = appearance
            m.location = status == .authorizedWhenInUse || status == .authorizedAlways ? L("While using") : (status == .notDetermined ? L("Not asked yet") : L("Off"))
            m.motion = CMMotionManager().isDeviceMotionAvailable ? L("On") : L("Off")
            m.health = WorkoutSaver.store.authorizationStatus(for: .workoutType()) == .sharingAuthorized ? L("On") : L("Off")
            m.watchConnected = WCSession.isSupported() && WCSession.default.isPaired
            m.watch = m.watchConnected ? L("Connected") : L("Not connected")
            m.confirmingDelete = confirming
            m.version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            m.profile = (account.profile.name, account.profile.initials, account.photoImage, account.status)
            m.signedIn = account.signedIn
            if Strava.isAvailable {
                let status = strava.connecting ? L("Connecting…") : strava.problem
                    ?? (strava.connected ? (strava.name.map { L("As %@. Tap to disconnect.", $0) } ?? L("Tap to disconnect."))
                                         : L("Your sessions as an activity, with route and laps"))
                m.strava = (status, strava.connected, strava.auto)
                on.strava = { if strava.connected { leaveStrava = true } else { Task { await strava.connect(); await strava.sendNew(library) } } }
                on.stravaAuto = { strava.auto = $0; if $0 { Task { await strava.sendNew(library) } } }
            }
            on.back = back; on.profile = { open(.profile) }
            on.speakTimes = { speak = $0 }; on.tapOnWrist = { tap = $0 }; on.hideRouteEnds = { hide = $0 }; on.appearance = { appearance = $0 }
            let settings = { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
            on.location = settings; on.motion = settings; on.health = settings
            on.skates = { open(.gear) }; on.rinks = rinks
            on.export = { export = .init(text: csv()) }
            // IN-4: pas bij de tweede tik.
            on.delete = { if confirming { library.deleteEverything(); confirming = false; Task { await account.sync(library, force: true) } } else { confirming = true } }
            on.keep = { confirming = false } }()
        SettingsScreen(m, on: on).sheet(item: $export) { Activity(items: [$0.text]) }
            .confirmationDialog(L("Disconnect from Strava?"), isPresented: $leaveStrava, titleVisibility: .visible) {
                Button(L("Disconnect"), role: .destructive) { Task { await strava.disconnect() } }
            } message: { Text(L("What is on Strava stays there.")) }
    }

    /// IN-5: alle sessies en rondes in één tabel.
    private func csv() -> String {
        var rows = ["start;sport;venue;place;distance_m;duration_s;lap;lap_s;estimate"]
        for s in library.sessions {
            let head = "\(s.start.ISO8601Format());\(s.sport.rawValue);\(s.venue.rawValue);\(library.place(s));\(Int(s.distance));\(Int(s.duration))"
            if s.laps.isEmpty { rows.append(head + ";;;") }
            for (i, l) in s.laps.enumerated() { rows.append(head + ";\(i + 1);\(String(format: "%.1f", l.duration));\(l.isEstimate ? 1 : 0)") }
        }
        return rows.joined(separator: "\n")
    }
}
