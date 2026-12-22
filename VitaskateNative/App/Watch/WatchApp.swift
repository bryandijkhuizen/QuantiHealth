import SwiftUI
import HealthKit
import WatchKit
import VitaskateKit
import VitaskateUI
import ScreensW

/// De iPhone kan de Watch-app openen om een sessie te starten.
final class WatchDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        NotificationCenter.default.post(name: .startFromPhone, object: workoutConfiguration)
    }
}

extension Notification.Name { static let startFromPhone = Notification.Name("startFromPhone") }

@main
struct VitaskateWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) private var delegate
    @StateObject private var recorder = SessionRecorder()
    @StateObject private var link = WatchLink.shared

    init() { VSFont.register() }

    var body: some Scene {
        WindowGroup {
            WatchRoot()
                .ignoresSafeArea()
                .environmentObject(recorder).environmentObject(link)
                .task { link.activate(); await recorder.recoverIfNeeded() }
        }
    }
}

struct WatchRoot: View {
    @EnvironmentObject private var recorder: SessionRecorder
    @EnvironmentObject private var link: WatchLink
    @AppStorage("sport") private var sport = Sport.ice
    @AppStorage("venue") private var venue = Venue.indoor
    @AppStorage("lapLength") private var length = 400
    @AppStorage("place") private var place = ""
    @State private var controls = false
    @State private var lapDone: Date?
    @State private var previous: Double?
    @State private var noGpsOK = false

    var body: some View {
        Group {
            switch recorder.phase {
            case .idle, .starting: start
            case .running, .paused, .saving: live
            case .finished: saved
            case .recovered: recovered
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .startFromPhone)) { n in
            guard recorder.phase == .idle, let c = n.object as? HKWorkoutConfiguration else { return }
            let v: Venue = c.locationType == .indoor ? .indoor : (venue == .indoor ? .tour : venue)
            begin(v)
        }
        .onChange(of: recorder.live.laps) { old, new in
            if new > old { previous = recorder.live.previousLap; lapDone = .now }
        }
    }

    private func begin(_ v: Venue) {
        controls = false; noGpsOK = false; lapDone = nil
        Task { await recorder.start(sport: sport, venue: v, lapLength: Double(length)) }
    }

    // W1
    private var start: some View {
        var m = WatchStartModel(), on = WatchStartActions()
        m.place = place.isEmpty ? L("%@ m rink", "\(length)") : place
        on.laps = { begin(venue == .tour ? (sport == .ice ? .indoor : .outdoor) : venue) }
        on.tour = { begin(.tour) }
        return WatchStartScreen(m, on: on)
    }

    @ViewBuilder private var live: some View {
        if controls || recorder.phase == .paused {
            // W4
            var on = WatchControlsActions()
            let _ = { on.resume = { if recorder.phase == .paused { recorder.togglePause() }; controls = false }
                on.end = { controls = false; Task { if recorder.isShort { await recorder.discard() } else { await recorder.finish() } } }
                on.addLap = { recorder.markLine() }
                on.lock = { if recorder.phase == .paused { recorder.togglePause() }; controls = false; WKInterfaceDevice.current().enableWaterLock() } }()
            WatchControlsScreen(.init(), on: on)
        } else {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in running }
        }
    }

    private func pause() { if recorder.phase == .running { recorder.togglePause() }; controls = true }

    @ViewBuilder private var running: some View {
        let live = recorder.live, elapsed = recorder.elapsed
        let heart = recorder.heartRate.map { "\(Int($0))" } ?? "–"
        if recorder.header?.venue == .tour {
            if live.lastLocation == nil, elapsed > 10, !noGpsOK {
                // W8
                var on = WatchNoGpsActions()
                let _ = { on.startAnyway = { noGpsOK = true } }()
                WatchNoGpsScreen(.init(), on: on)
            } else {
                // W5. Na 15 seconden zonder GPS een streepje in plaats van een oude snelheid (FO-4).
                var m = WatchTourModel(), on = WatchTourActions()
                let _ = { let fresh = live.lastLocation.map { elapsed - $0 < 15 } ?? false
                    m.speed = fresh ? (live.speed.map { one($0 * 3.6) } ?? "–") : "–"
                    m.km = one(live.distance / 1000); m.time = Format.clock(elapsed); m.heart = heart
                    on.tap = pause }()
                WatchTourScreen(m, on: on)
            }
        } else if let done = lapDone, Date().timeIntervalSince(done) < 3, let last = live.lastLap {
            // W3
            var m = WatchLapDoneModel(), on = WatchLapDoneActions()
            let _ = { m.lap = "\(live.laps)"; m.time = one(last)
                if let p = previous { m.difference = one(abs(last - p)); m.faster = last <= p } else { m.difference = "" }
                on.tap = { lapDone = nil } }()
            WatchLapDoneScreen(m, on: on)
        } else {
            // W2
            var m = WatchLapModel(), on = WatchLapActions()
            let _ = { m.lap = "\(live.laps + 1)"; m.current = one(max(0, elapsed - (live.lapStart ?? 0)))
                m.last = live.lastLap.map(one) ?? "–"; m.lastIsEstimate = recorder.header?.venue == .indoor
                m.km = one(Double(live.laps) * (recorder.header?.lapLength ?? 400) / 1000); m.heart = heart
                on.tap = pause }()
            WatchLapScreen(m, on: on)
        }
    }

    private func one(_ v: Double) -> String { N1(v) }

    // W6 en W9
    @ViewBuilder private var saved: some View {
        let live = recorder.live
        if link.waiting > 0 {
            var m = WatchWaitingModel(), on = WatchWaitingActions()
            let _ = { m.laps = "\(live.laps)"; on.done = recorder.reset }()
            WatchWaitingScreen(m, on: on)
        } else {
            var m = WatchSavedModel(), on = WatchSavedActions()
            let _ = { m.laps = "\(live.laps)"; m.km = one(max(live.distance, Double(live.laps) * (recorder.header?.lapLength ?? 0)) / 1000)
                m.time = Format.clock(recorder.elapsed); on.done = recorder.reset }()
            WatchSavedScreen(m, on: on)
        }
    }

    /// FO-10. Het ontwerp heeft hier geen eigen horlogescherm voor; dit volgt de opbouw van de andere.
    private var recovered: some View {
        ScrollView {
            VStack(spacing: 8) {
                T("Your session is safe").grotesk(18, line: 22)
                if recorder.canContinue { Button { recorder.continueRecovered() } label: { T("Go on skating") }.buttonStyle(.pri) }
                Button { Task { await recorder.saveRecovered() } } label: { T("Save and stop") }.buttonStyle(.sec)
                Button { Task { await recorder.discard() } } label: { T("Delete") }.buttonStyle(.sec)
            }
            .padding(12)
        }
        .foregroundStyle(.ink)
    }
}
