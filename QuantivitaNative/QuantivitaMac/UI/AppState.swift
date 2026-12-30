import SwiftUI

@MainActor
@Observable
final class AppState {
    enum Page: Hashable {
        case overview, workouts, body, heart, nutrition, activity
        case sport(Sport)
        /// One run, opened from a table.
        case workout(String)

        var title: String {
            switch self {
            case .overview: "Overview"
            case .workouts: "All workouts"
            case .body: "Body"
            case .heart: "Heart"
            case .nutrition: "Nutrition"
            case .activity: "Activity"
            case .sport(let s): s.title
            case .workout: "Workout"
            }
        }
    }

    enum Appearance: String, CaseIterable, Identifiable {
        case dark, light, system

        var id: String { rawValue }
        var label: String { rawValue.capitalized }

        var scheme: ColorScheme? {
            switch self {
            case .dark: .dark
            case .light: .light
            case .system: nil
            }
        }
    }

    /// Where the data comes from.
    enum Mode: Equatable {
        case signedOut
        /// Looking around with the invented log.
        case sample
        case server
    }

    var page: Page = .overview
    var periodKey: PeriodKey = .days90
    var compare = true
    /// Dark is the default look.
    var appearance: Appearance = .dark
    /// "Outdoor", "Ice": what a sport page is narrowed to. No entry shows everything.
    var filters: [Sport: String] = [:]
    /// The ice session whose laps are shown.
    var lapSession: String?
    /// The sport "All workouts" is narrowed to.
    var workoutsSport: Sport?
    /// A made-up workout in progress for the sample log: only set from the command line, to check that screen.
    var sampleLive: LiveWorkout?
    /// The list of sources under the sync status; the banner about missing data opens it too.
    var showSources = false
    /// The workout in progress, if any.
    /// nil until the measurements are there.
    var body: BodyMeasurements? {
        mode == .sample ? dashboard.map { BodyMeasurements.sample(today: $0.data.today) } : sync?.body
    }

    var live: LiveWorkout? { mode == .sample ? sampleLive : mode == .server ? sync?.live : nil }

    /// Where the cursor of an opened run starts: only set from the command line, to check that screen.
    var debugCursorKm: Double?
    /// A chart or table on the page to scroll to, set by an insight link.
    var scrollTarget: String?

    private(set) var mode: Mode = .signedOut
    private(set) var sync: SyncEngine?
    private(set) var account: MacSession?
    /// Shown on the sign-in screen.
    var signInMessage: String?

    private var sampleData: Dashboard?
    /// Details of opened workouts from the sample log.
    private var sampleDetails: [String: WorkoutDetail] = [:]
    private let keychain = SessionKeychain()

    init() {
        if let stored = keychain.load() { connect(stored) }
    }

    /// Comparing is off for "All time", which has no previous period.
    var compareOn: Bool { compare && periodKey != .all }

    /// What the pages show, or nil while there is nothing yet.
    var dashboard: Dashboard? {
        switch mode {
        case .signedOut: nil
        case .sample: sampleData
        case .server: sync?.server?.dashboard(now: Date(), newIDs: sync?.newIDs ?? [])
        }
    }

    /// Opens a workout: a run gets its own page, another sport goes to its sport page.
    func open(_ workout: DashWorkout) {
        if workout.sport == .running { go(.workout(workout.id)) } else { open(workout.sport) }
    }

    /// Opens a sport's page, or its workouts when it has none.
    func open(_ sport: Sport) {
        if sport.hasPage {
            go(.sport(sport))
        } else {
            workoutsSport = sport
            go(.workouts)
        }
    }

    /// What was measured along a workout, once it has been loaded. nil while loading or when there is none.
    func detail(_ id: String) -> WorkoutDetail? {
        mode == .sample ? sampleDetails[id] : sync?.details[id]
    }

    func loadDetail(_ workout: DashWorkout) async {
        if mode == .sample {
            sampleDetails[workout.id] = WorkoutDetail.sample(for: workout)
        } else {
            await sync?.loadDetail(workout.id)
        }
    }

    func go(_ page: Page, target: String? = nil) {
        self.page = page
        scrollTarget = target
    }

    func showSample() {
        guard let url = Bundle.main.url(forResource: "SampleTraining", withExtension: "json"),
              let sample = try? Dashboard.loadSample(from: url) else {
            signInMessage = "The sample data could not be read."
            return
        }
        sampleData = sample
        mode = .sample
    }

    #if DEBUG
    /// The sample data as if the iPhone went silent four days ago, to check that state.
    /// The sample has no swims: adds two a week for the screenshots.
    func addSampleSwims() {
        guard var sample = sampleData else { return }
        let today = sample.data.today
        for back in stride(from: 2, to: 180, by: 3) where back % 2 == 0 || back % 9 == 0 {
            let day = today - back, x = Double(day), open = back % 21 == 0
            let km = open ? 1.8 + sin(x) * 0.3 : 1.2 + Double(back % 4) * 0.2
            let pace = (open ? 128 : 118) + Double(back) / 20 + sin(x / 3) * 3
            sample.data.log.append(DashWorkout(
                id: "swim-\(back)", sport: .swimming, day: day, startMinute: 7 * 60 + 10, title: open ? "Open water swim" : "Pool swim",
                seconds: (km * 10 * pace).rounded(), heartRate: back % 15 == 0 ? nil : (132 + sin(x) * 5).rounded(), distanceKm: km,
                openWater: open, swolf: open ? nil : (40 + Double(back) / 30 + sin(x / 2) * 1.5).rounded(),
                poolLengthMeters: open ? nil : 25, strokeRate: (27 + sin(x) * 2).rounded()))
        }
        sample.data.log.sort(by: DashWorkout.newestFirst)
        sampleData = sample
    }

    func makeSampleStale() {
        guard var sample = sampleData else { return }
        let asOf = sample.data.today - 4
        sample.data.asOf = asOf
        sample.data.log.removeAll { $0.day > asOf }
        sample.staleSince = Calendar.current.date(bySettingHour: 21, minute: 40, second: 0, of: Date().addingTimeInterval(-4 * 86400))
        sampleData = sample
    }
    #endif

    func leaveSample() {
        mode = .signedOut
        page = .overview
    }

    /// After Apple confirmed who this is.
    func signIn(identityToken: String, nonce: String) async {
        do {
            let answer = try await ServerClient().signIn(identityToken: identityToken, nonce: nonce)
            let session = MacSession(accountId: answer.accountId, token: answer.token)
            keychain.save(session)
            signInMessage = answer.hasQuantivita ? nil : "No Quantivita data for this Apple ID yet. Open Quantivita on your iPhone and let it sync."
            connect(session)
        } catch {
            signInMessage = error.localizedDescription
        }
    }

    func connect(_ session: MacSession) {
        sync?.stop()
        account = session
        let engine = SyncEngine(account: session)
        sync = engine
        mode = .server
        engine.start()
    }

    /// Signs this Mac out and removes what it stored.
    func signOut() {
        sync?.stop()
        if let account {
            SyncEngine.removeStored(account)
            Task { await ServerClient().signOut(account) }
        }
        keychain.delete()
        account = nil
        sync = nil
        mode = .signedOut
        page = .overview
    }

    /// The server no longer accepts the token: back to the sign-in screen, keeping nothing.
    func handleRefused() {
        guard sync?.refused == true else { return }
        signOut()
        signInMessage = "This Mac was signed out. Sign in again."
    }
}
