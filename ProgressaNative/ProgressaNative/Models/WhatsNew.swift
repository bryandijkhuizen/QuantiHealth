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
        WhatsNewRelease(version: "2.15.0", items: [
            WhatsNewItem(
                symbol: "applewatch",
                title: "Record with Apple, link in Progressa",
                detail: "Progressa keeps your exercises and sets, and no longer measures or saves anything in Apple Health. Record with the Workout app on your Apple Watch and link it when you are done."
            ),
            WhatsNewItem(
                symbol: "square.and.arrow.up",
                title: "Your exercises on Strava",
                detail: "Is Strava connected in Quantivita? Then Progressa adds your exercises, sets and weights to the recording Strava takes from your Apple Watch."
            )
        ]),
        WhatsNewRelease(version: "2.14.0", items: [
            WhatsNewItem(
                symbol: "applewatch",
                title: "Record with Apple, link in Progressa",
                detail: "Progressa no longer saves a workout of its own in Apple Health. Record with the Workout app on your Apple Watch and link it when you are done. You can turn saving back on under Me, in Workout settings."
            ),
            WhatsNewItem(
                symbol: "square.and.arrow.up",
                title: "Share to Strava",
                detail: "Is Strava connected in Quantivita? Then you can send a finished workout to Strava, with your exercises, sets and weights."
            )
        ]),
        WhatsNewRelease(version: "2.13.0", items: [
            WhatsNewItem(
                symbol: "square.and.arrow.up",
                title: "Share to Strava",
                detail: "Is Strava connected in Quantivita? Then you can send a finished workout to Strava, with your exercises, sets and weights."
            )
        ]),
        WhatsNewRelease(version: "2.12.1", items: [
            WhatsNewItem(
                symbol: "doc.text",
                title: "Clearer about ads",
                detail: "The screen about your data now says that the free version shows ads. That is why we ask you to agree again."
            ),
            WhatsNewItem(
                symbol: "person.badge.shield.checkmark",
                title: "For people aged 16 and over",
                detail: "A new account needs a birthdate that fits our terms."
            )
        ]),
        WhatsNewRelease(version: "2.12.0", items: [
            WhatsNewItem(
                symbol: "rectangle.bottomthird.inset.filled",
                title: "Ads in the free version",
                detail: "A small banner on Stats, Strength progress, My exercises and Appearance helps keep the free version free. Never during a workout."
            ),
            WhatsNewItem(
                symbol: "hand.tap",
                title: "Your choice",
                detail: "Ads are never personalized, and Google never gets your workouts or health data. Where the law asks for it, you choose first and can change it under Me."
            ),
            WhatsNewItem(
                symbol: "star",
                title: "No ads with Pro",
                detail: "With Progressa Pro you see no ads at all."
            )
        ]),
        WhatsNewRelease(version: "2.11.0", items: [
            WhatsNewItem(
                symbol: "person.2",
                title: "Train with friends",
                detail: "Find people, send a request or share your invite link. New accounts are private: you decide who follows you."
            ),
            WhatsNewItem(
                symbol: "bubble.left.and.bubble.right",
                title: "A new feed",
                detail: "Share a finished workout, with a photo if you like. Like, comment and reply. Your heart rate and calories are never shown to others."
            ),
            WhatsNewItem(
                symbol: "bell",
                title: "Notifications work again",
                detail: "See who liked, commented or wants to follow you, and choose what you hear about."
            ),
            WhatsNewItem(
                symbol: "hand.raised",
                title: "You are in control",
                detail: "Block or mute someone, or report a post, comment or person."
            ),
        ]),
        WhatsNewRelease(version: "2.10.0", items: [
            WhatsNewItem(
                symbol: "dumbbell",
                title: "All about strength",
                detail: "Progressa is for strength training only now. Runs, rides and outdoor recording are gone, and your plans show their strength days."
            ),
            WhatsNewItem(
                symbol: "applewatch",
                title: "One workout at a time",
                detail: "A workout on your iPhone and your Apple Watch is the same workout. You can't start a second one by accident."
            ),
            WhatsNewItem(
                symbol: "chart.line.uptrend.xyaxis",
                title: "Progressa Pro",
                detail: "See your full strength history, Progress Index, sets per muscle group and exercises that are stuck. Everything for training stays free."
            ),
        ]),
        WhatsNewRelease(version: "2.9.0", items: [
            WhatsNewItem(
                symbol: "applewatch",
                title: "Progressa on your Apple Watch",
                detail: "Start a strength workout, run, ride, walk or hike on your wrist, or today's session from your plan."
            ),
            WhatsNewItem(
                symbol: "dumbbell",
                title: "Log sets from your wrist",
                detail: "Log weight, reps and reps in reserve next to last time's sets. The rest timer taps you when it's time, and your iPhone stays in sync."
            ),
            WhatsNewItem(
                symbol: "heart",
                title: "Live heart rate from your watch",
                detail: "See it on your iPhone during a workout. Out of reach of your phone, your watch keeps recording and syncs later."
            ),
        ]),
        WhatsNewRelease(version: "2.8.0", items: [
            WhatsNewItem(
                symbol: "timer",
                title: "Rest timer and faster sets",
                detail: "See last time's sets next to today's, log reps in reserve and use the rest timer. A set that can't be saved stays on your phone until it is."
            ),
            WhatsNewItem(
                symbol: "figure.run",
                title: "Outdoor recording with the screen off",
                detail: "Runs and rides keep recording in your pocket, with live heart rate, GPS strength and time per kilometer."
            ),
            WhatsNewItem(
                symbol: "chart.line.uptrend.xyaxis",
                title: "Progress, performance and weekly goals",
                detail: "Stats now shows your estimated 1RM, sets per muscle group, fastest times and Progress Index. Your weekly goals are under Workouts."
            ),
            WhatsNewItem(
                symbol: "heart",
                title: "Strength workouts in Apple Health",
                detail: "Finished strength workouts are saved to Apple Health once, or linked to the recording from your watch."
            ),
        ]),
        WhatsNewRelease(version: "2.7.0", items: [
            WhatsNewItem(
                symbol: "calendar",
                title: "Your training plans are here",
                detail: "Create, edit and schedule plans under Workouts, and start a planned session from there. Plans you already had in Quantivita appear by themselves."
            ),
            WhatsNewItem(
                symbol: "sparkles",
                title: "Review AI suggestions",
                detail: "When your AI assistant proposes a change to a plan, you accept or dismiss it here."
            ),
            WhatsNewItem(
                symbol: "app.badge",
                title: "New logo",
                detail: "Progressa has a new icon: a rising barbell."
            ),
        ]),
        WhatsNewRelease(version: "2.6.0", items: [
            WhatsNewItem(
                symbol: "heart.text.square",
                title: "Measurements in Apple Health",
                detail: "Body measurements you save here, like your weight and waist, are now also written to Apple Health, so your other apps see them too."
            ),
        ]),
        WhatsNewRelease(version: "2.5.1", items: [
            WhatsNewItem(
                symbol: "wrench.and.screwdriver",
                title: "No more empty workouts",
                detail: "Workouts recorded in Quantivita no longer show up as empty workouts in your list. Your logged sessions are unchanged."
            ),
        ]),
        WhatsNewRelease(version: "2.5.0", items: [
            WhatsNewItem(
                symbol: "paintpalette",
                title: "A fresh new look",
                detail: "Every screen has a new design with clearer type and colors, so your training is easier to read at a glance."
            ),
            WhatsNewItem(
                symbol: "fork.knife",
                title: "Food diary removed",
                detail: "Progressa now focuses on training, measurements and supplements. The food diary is no longer part of the app."
            ),
        ]),
        WhatsNewRelease(version: "2.4.1", items: [
            WhatsNewItem(
                symbol: "wrench.and.screwdriver",
                title: "Fixed a crash on launch",
                detail: "Progressa could close right after opening when your workout list was long. It now opens normally again."
            ),
        ]),
        WhatsNewRelease(version: "2.4.0", items: [
            WhatsNewItem(
                symbol: "sparkles",
                title: "See what’s new after every update",
                detail: "From now on, a short summary like this one appears once after each update, so you always know what changed."
            ),
            WhatsNewItem(
                symbol: "wrench.and.screwdriver",
                title: "Fixes and improvements",
                detail: "Behind-the-scenes improvements to keep Progressa fast and reliable."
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
