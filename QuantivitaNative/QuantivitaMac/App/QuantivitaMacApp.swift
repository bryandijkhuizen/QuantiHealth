import SwiftUI

@main
struct QuantivitaMacApp: App {
    @State private var state: AppState

    init() {
        let state = AppState()
        // For checking a screen from the command line: -page running -period 30 -appearance light
        let defaults = UserDefaults.standard
        var openRun: String?
        if let page = defaults.string(forKey: "page") {
            switch page {
            case "overview": state.page = .overview
            case "plan": state.page = .plan
            case "body": state.page = .body
            case "heart": state.page = .heart
            case "nutrition": state.page = .nutrition
            case "activity": state.page = .activity
            case "workouts": state.page = .workouts
            // -page run opens the newest run once the log is there; -page run:<id> a given one.
            case "run": openRun = ""
            default:
                if page.hasPrefix("run:") { openRun = String(page.dropFirst(4)) }
                else if let sport = Sport(rawValue: page) { state.page = .sport(sport) }
            }
        }
        if let period = defaults.string(forKey: "period").flatMap(PeriodKey.init) { state.periodKey = period }
        if let appearance = defaults.string(forKey: "appearance").flatMap(AppState.Appearance.init) { state.appearance = appearance }
        state.scrollTarget = defaults.string(forKey: "scroll")
        if defaults.bool(forKey: "sample") { state.showSample() }
        if let openRun, let run = state.dashboard?.data.log.first(where: { $0.sport == .running && (openRun.isEmpty || $0.id == openRun) }) {
            state.page = .workout(run.id)
            if let km = Double(defaults.string(forKey: "cursor") ?? "") { state.debugCursorKm = km }
        }
        #if DEBUG
        if defaults.bool(forKey: "stale") { state.makeSampleStale() }
        if defaults.string(forKey: "page") == "swimming" { state.addSampleSwims() }
        // -live run | lost: a made-up workout in progress on the sample log, to check that screen.
        if let kind = defaults.string(forKey: "live"), state.mode == .sample {
            let n = 90, now = Date()
            let trail = (0...140).map { i -> [Double] in
                let a = Double(i) / 240 * 2 * .pi, r = 1 + 0.22 * sin(3 * a) + 0.1 * cos(5 * a)
                return [0.004 * r * sin(a), 0.007 * r * cos(a)]
            }
            // In parts, with their types: as one expression the compiler on GitHub gives up on it.
            let received: Date = kind == "lost" ? now.addingTimeInterval(-340) : now.addingTimeInterval(3600)
            let speed: Double = 1000.0 / 346.0
            let heartRates: [Double] = (0..<n).map { i -> Double in
                let t = Double(i)
                return 140.0 + 4.0 * sin(t / 7.0) + t / 30.0
            }
            state.sampleLive = LiveWorkout(
                id: "sample-live", sport: .running, state: .running, startedAt: now.addingTimeInterval(-1503),
                receivedAt: received, elapsedSeconds: 1503,
                heartRate: 143, distanceKm: 4.21, speedMetersPerSecond: speed, trail: trail,
                heartRates: heartRates)
        }
        // To try the app against a local test server without Apple: an account of that server.
        if let id = defaults.string(forKey: "QuantivitaDevAccount"), let token = defaults.string(forKey: "QuantivitaDevToken") {
            state.connect(MacSession(accountId: id, token: token))
        }
        // To check a screen while the display is off: the window draws itself into PNG files.
        // -snapshot /path/a.png,/path/b.png -snapshotDelay 6 (seconds before each picture)
        if let paths = defaults.string(forKey: "snapshot")?.split(separator: ",").map(String.init), !paths.isEmpty {
            let delay = max(defaults.double(forKey: "snapshotDelay"), 3)
            let width = defaults.double(forKey: "windowWidth")
            Task { @MainActor in
                // -windowWidth 1100: the narrowest window the app supports.
                if width > 0 {
                    try? await Task.sleep(for: .seconds(1))
                    NSApp.windows.first { $0.contentView != nil && $0.frame.width > 600 }?.setContentSize(NSSize(width: width, height: 900))
                }
                for path in paths {
                    try? await Task.sleep(for: .seconds(delay))
                    guard let view = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 600 })?.contentView,
                          let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: image)
                    try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                NSApp.terminate(nil)
            }
        }
        #endif
        _state = State(initialValue: state)
    }

    var body: some Scene {
        Window("Quantivita", id: "main") {
            RootView().environment(state)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                switch state.mode {
                case .server: Button("Sign Out") { state.signOut() }
                case .sample: Button("Leave Sample Data") { state.leaveSample() }
                case .signedOut: EmptyView()
                }
            }
            CommandMenu("Go") {
                Button("Overview") { state.go(.overview) }.keyboardShortcut("1")
                Button("Plan") { state.go(.plan) }.keyboardShortcut("2")
                ForEach(Array(Sport.allCases.enumerated()), id: \.element) { i, sport in
                    Button(sport.title) { state.go(.sport(sport)) }.keyboardShortcut(KeyEquivalent(Character(String(i + 3))))
                }
                Button("All workouts") { state.go(.workouts) }.keyboardShortcut("8")
                Button("Heart") { state.go(.heart) }.keyboardShortcut("9")
                Button("Activity") { state.go(.activity) }
                Button("Nutrition") { state.go(.nutrition) }
                Button("Body") { state.go(.body) }.keyboardShortcut("0")
            }
            CommandGroup(after: .toolbar) {
                Button("Sync Now") { Task { await state.sync?.syncNow() } }
                    .keyboardShortcut("r")
                    .disabled(state.sync == nil)
            }
            CommandMenu("Period") {
                ForEach(PeriodKey.allCases) { key in
                    Button(key.label) { state.periodKey = key }
                }
                Divider()
                Button(state.compare ? "Stop comparing with previous period" : "Compare with previous period") { state.compare.toggle() }
                    .keyboardShortcut("k")
                    .disabled(state.periodKey == .all)
            }
            CommandGroup(after: .toolbar) {
                Picker("Appearance", selection: Binding(get: { state.appearance }, set: { state.appearance = $0 })) {
                    ForEach(AppState.Appearance.allCases) { Text($0.label).tag($0) }
                }
            }
        }
    }
}
