import Foundation

/// One line in the "What's New" sheet shown once after an update.
struct WhatsNewItem: Identifiable, Equatable {
    let symbol: String
    let title: String
    let detail: String
    var id: String { title }
}

/// Release notes for one marketing version (CFBundleShortVersionString).
struct WhatsNewRelease: Equatable {
    let version: String
    let items: [WhatsNewItem]
}

/// Plain-language release notes, newest first. Add an entry for every version that ships
/// to TestFlight / the App Store; a version without an entry shows no sheet.
enum WhatsNewCatalog {
    static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(version: "2.14.0", items: [
            WhatsNewItem(
                symbol: "dumbbell",
                title: "Training moved to Progressa",
                detail: "Plan and log strength workouts in Progressa. They still show up here, with their sets, next to everything from Apple Health. Performance is under Trends."
            ),
            WhatsNewItem(
                symbol: "stopwatch",
                title: "Lap times from Vitaskate",
                detail: "Open a skating workout to see all your laps and your best one."
            ),
            WhatsNewItem(
                symbol: "fork.knife",
                title: "Your food plan from Vitaplate",
                detail: "Today shows what you ate next to your plan. Tap it to see earlier days."
            ),
        ]),
        WhatsNewRelease(version: "2.13.5", items: [
            WhatsNewItem(
                symbol: "bolt",
                title: "New workouts show up faster",
                detail: "A workout appears in your log as soon as Apple Health has it, without pulling to refresh. Heart rate and route follow a moment later."
            ),
        ]),
        WhatsNewRelease(version: "2.13.4", items: [
            WhatsNewItem(
                symbol: "stopwatch",
                title: "Strength workouts show their real duration",
                detail: "A finished workout no longer shows an estimate that could be twice as long. While you are still logging, the duration is a dash."
            ),
        ]),
        WhatsNewRelease(version: "2.13.3", items: [
            WhatsNewItem(
                symbol: "mountain.2",
                title: "Elevation for indoor rides",
                detail: "A workout without a route, such as a Vitaride ride, now shows the elevation gain its app recorded."
            ),
        ]),
        WhatsNewRelease(version: "2.13.2", items: [
            WhatsNewItem(
                symbol: "checkmark.circle",
                title: "No more double sets",
                detail: "Changing a set right after you entered it could save it twice. It is now saved once."
            ),
            WhatsNewItem(
                symbol: "arrow.triangle.merge",
                title: "Better merge suggestions",
                detail: "Two recordings are only suggested as one split activity when they come from the same watch or app."
            ),
        ]),
        WhatsNewRelease(version: "2.13.1", items: [
            WhatsNewItem(
                symbol: "timer",
                title: "No guessed workout time",
                detail: "A strength workout you are still logging no longer shows a made-up duration. The real time appears once you finish it."
            ),
        ]),
        WhatsNewRelease(version: "2.13.0", items: [
            WhatsNewItem(
                symbol: "desktopcomputer",
                title: "Ready for Quantivita on the Mac",
                detail: "Your workouts, routes and daily figures now reach Quantivita for Mac, and a workout in progress shows up there while you train."
            ),
            WhatsNewItem(
                symbol: "ruler",
                title: "All your body measurements",
                detail: "Measurements you save in Progressa, like waist, chest and arms, now appear in Quantivita next to your weight."
            ),
            WhatsNewItem(
                symbol: "wrench.and.screwdriver",
                title: "Scores that match",
                detail: "Your recovery and sleep scores could differ by one point between screens. They now show the same number everywhere."
            ),
        ]),
        WhatsNewRelease(version: "2.12.1", items: [
            WhatsNewItem(
                symbol: "square.grid.2x2",
                title: "Widgets show up again",
                detail: "The Home Screen widgets stayed black on some iPhones. They now show your Body Battery, recovery, stress and energy as intended."
            ),
        ]),
        WhatsNewRelease(version: "2.12.0", items: [
            WhatsNewItem(
                symbol: "calendar",
                title: "Every day complete",
                detail: "Your sleep, recovery and other daily figures are now saved for each day, also for days you did not open Quantivita."
            ),
            WhatsNewItem(
                symbol: "arrow.triangle.2.circlepath",
                title: "Your history brought up to date",
                detail: "The first time you open this version, Quantivita reads your past days from Apple Health again. This can take a moment."
            ),
        ]),
        WhatsNewRelease(version: "2.11.0", items: [
            WhatsNewItem(
                symbol: "square.grid.2x2",
                title: "Widgets for your Home Screen",
                detail: "Add Body Battery, recovery, stress and today's energy to your Home Screen or Lock Screen. Touch and hold the Home Screen, tap Edit and choose Add Widget."
            ),
            WhatsNewItem(
                symbol: "flame",
                title: "Your day at a glance",
                detail: "The Today widget shows all three scores together, and the large one adds your active and resting energy. Open Quantivita now and then to keep them up to date."
            ),
        ]),
        WhatsNewRelease(version: "2.10.0", items: [
            WhatsNewItem(
                symbol: "figure.pool.swim",
                title: "Swims in more detail",
                detail: "Quantivita now reads your swimming distance, strokes and lengths from Apple Health, so your assistant can look at pace and strokes per length. Apple Health asks for your permission once."
            ),
            WhatsNewItem(
                symbol: "figure.run",
                title: "More from your runs",
                detail: "Speed, cadence, power and running form from your runs are now available to your assistant, per run and as a trend over time."
            ),
        ]),
        WhatsNewRelease(version: "2.9.11", items: [
            WhatsNewItem(
                symbol: "scalemass",
                title: "Typed measurements count",
                detail: "Weight, height and body fat you type in your health profile are now saved to Apple Health as measurements, so your trends and your other Vita apps see them."
            ),
            WhatsNewItem(
                symbol: "list.bullet.rectangle",
                title: "Your log after signing in",
                detail: "The log no longer stays empty right after you sign in."
            ),
        ]),
        WhatsNewRelease(version: "2.9.9", items: [
            WhatsNewItem(
                symbol: "applewatch",
                title: "Silent watch recording",
                detail: "Start on your iPhone and your Apple Watch quietly records heart rate and more. You control everything on your iPhone."
            ),
            WhatsNewItem(
                symbol: "figure.run",
                title: "Runs, rides and walks with heart rate",
                detail: "Outdoor activities now record through your watch too, with heart rate, distance and route."
            ),
            WhatsNewItem(
                symbol: "lock.iphone",
                title: "Live Activity",
                detail: "Follow your workout on the Lock Screen, in the Dynamic Island and on your watch."
            ),
        ]),
        WhatsNewRelease(version: "2.9.8", items: [
            WhatsNewItem(
                symbol: "figure.yoga",
                title: "Mobility tag",
                detail: "Yoga and Pilates sessions are tagged Mobility in your log."
            ),
            WhatsNewItem(
                symbol: "bicycle",
                title: "Vitaride rides",
                detail: "Rides from Vitaride now show Vitaride as their app, just like Zwift rides."
            ),
            WhatsNewItem(
                symbol: "figure.walk",
                title: "Steps on walks",
                detail: "Walks, hikes and runs now show the steps you took during them."
            ),
        ]),
        WhatsNewRelease(version: "2.9.7", items: [
            WhatsNewItem(
                symbol: "mountain.2",
                title: "Elevation on Strava rides",
                detail: "Rides that reach Apple Health through Strava now show their climbing from Strava instead of 0 m."
            ),
        ]),
        WhatsNewRelease(version: "2.9.6", items: [
            WhatsNewItem(
                symbol: "bicycle",
                title: "Ride details fill in reliably",
                detail: "Power, heart rate and the route from Strava now load when you open a ride or return to the app, also for rides from Vitaride."
            ),
        ]),
        WhatsNewRelease(version: "2.9.5", items: [
            WhatsNewItem(
                symbol: "link",
                title: "Training logs find their Apple Watch workout",
                detail: "A training log is now linked to the strength workout on your Apple Watch when they start and end within a few minutes of each other."
            ),
            WhatsNewItem(
                symbol: "heart",
                title: "Heart rate fills in later",
                detail: "When your watch delivers heart rate after the workout has synced, Quantivita now picks it up afterwards."
            ),
        ]),
        WhatsNewRelease(version: "2.9.4", items: [
            WhatsNewItem(
                symbol: "sun.max",
                title: "A calmer light mode",
                detail: "Light mode uses softer backgrounds and cards, so it's easier on the eyes. Dark mode stays the same."
            ),
        ]),
        WhatsNewRelease(version: "2.9.3", items: [
            WhatsNewItem(
                symbol: "list.bullet.rectangle",
                title: "Every workout in your training log",
                detail: "Your training log now lists every workout, also ones without sets or without an Apple Health activity, and no longer shows a week twice."
            ),
        ]),
        WhatsNewRelease(version: "2.9.2", items: [
            WhatsNewItem(
                symbol: "list.bullet.rectangle",
                title: "Finished workouts show up right away",
                detail: "When you finish a workout it appears in your log immediately, also when you didn't log any sets."
            ),
        ]),
        WhatsNewRelease(version: "2.9.1", items: [
            WhatsNewItem(
                symbol: "app.badge",
                title: "A new app icon",
                detail: "Quantivita has a new icon: a ring with a heartbeat that ends in a dot, the tail of the Q."
            ),
        ]),
        WhatsNewRelease(version: "2.9.0", items: [
            WhatsNewItem(
                symbol: "applewatch",
                title: "Start your own watch workout",
                detail: "Turn off Record with Apple Watch in You to start workouts on your watch yourself. Quantivita then won't record one in Apple Health."
            ),
            WhatsNewItem(
                symbol: "link",
                title: "Link it afterwards",
                detail: "Tap Link Apple Health workout on a training to pick the workout you recorded. They show as one in your log."
            ),
        ]),
        WhatsNewRelease(version: "2.8.0", items: [
            WhatsNewItem(
                symbol: "paintpalette",
                title: "A fresh new look",
                detail: "Quantivita has a new style: calmer colors, one mint accent and a new typeface for titles and numbers. It follows your light or dark setting."
            ),
            WhatsNewItem(
                symbol: "applewatch",
                title: "Matching Apple Watch app",
                detail: "The Watch app and the Body Battery widget use the same new colors."
            ),
        ]),
        WhatsNewRelease(version: "2.7.1", items: [
            WhatsNewItem(
                symbol: "link",
                title: "Progressa is part of your account",
                detail: "Your Progressa workouts and strength progress now come straight from your account. There is nothing left to connect or disconnect."
            ),
        ]),
        WhatsNewRelease(version: "2.7.0", items: [
            WhatsNewItem(
                symbol: "person.crop.circle.badge.checkmark",
                title: "Scores built around you",
                detail: "Recovery and your daily scores now compare against your own normal from the last two months, not a generic average."
            ),
            WhatsNewItem(
                symbol: "chart.xyaxis.line",
                title: "New insight screens",
                detail: "Training load, sleep, performance, recovery and strength progress each have their own screen with clear charts."
            ),
            WhatsNewItem(
                symbol: "calendar",
                title: "Weekly and monthly reports",
                detail: "See how this week or month compares to the one before, and share it as an image."
            ),
            WhatsNewItem(
                symbol: "applewatch",
                title: "Workouts show up faster",
                detail: "Workouts from Apple Health and your Apple Watch now appear in Quantivita almost right away."
            ),
            WhatsNewItem(
                symbol: "hand.tap",
                title: "Tap to see more",
                detail: "Cards on Today, like Body Battery, steps and energy, now open a detailed view."
            ),
            WhatsNewItem(
                symbol: "wrench.and.screwdriver",
                title: "Fixes and polish",
                detail: "Text and charts fit better on smaller iPhones, plus lots of small fixes."
            )
        ])
    ]

    static func release(for version: String) -> WhatsNewRelease? {
        releases.first { $0.version == version }
    }
}

/// Decides whether the "What's New" sheet should appear and remembers that it was seen.
/// Shown once per version, only to people who already used the app before this launch.
struct WhatsNewStore {
    static let lastSeenKey = "whatsNew.lastSeenVersion"

    let defaults: UserDefaults
    let currentVersion: String
    let releases: [WhatsNewRelease]

    init(
        defaults: UserDefaults = .standard,
        currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
        releases: [WhatsNewRelease] = WhatsNewCatalog.releases
    ) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.releases = releases
    }

    var lastSeenVersion: String? { defaults.string(forKey: Self.lastSeenKey) }

    /// Returns the notes to show now, or nil. A brand-new install (no saved account at launch
    /// and nothing recorded yet) and a version without notes are marked seen silently.
    func pendingRelease(isReturningUser: Bool) -> WhatsNewRelease? {
        guard lastSeenVersion != currentVersion else { return nil }
        guard lastSeenVersion != nil || isReturningUser,
              let release = releases.first(where: { $0.version == currentVersion }),
              !release.items.isEmpty else {
            markSeen()
            return nil
        }
        return release
    }

    func markSeen() {
        defaults.set(currentVersion, forKey: Self.lastSeenKey)
    }
}
