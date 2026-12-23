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
        WhatsNewRelease(version: "0.3.4", items: [
            WhatsNewItem(
                symbol: "bolt.horizontal",
                title: String(localized: "Changes arrive right away"),
                detail: String(localized: "With an account and Vitaplate open, a plan your assistant proposes and a change in Quantivita or another Vita app show up at once, without opening the app again.")
            ),
        ]),
        WhatsNewRelease(version: "0.3.3", items: [
            WhatsNewItem(
                symbol: "wand.and.stars",
                title: String(localized: "Your profile follows Quantivita"),
                detail: String(localized: "With an account, Vitaplate takes your height, age and sex from Quantivita, also when you filled them in earlier. What you change in About you from now on stays as you set it.")
            ),
            WhatsNewItem(
                symbol: "arrow.triangle.2.circlepath",
                title: String(localized: "One profile for your Vita apps"),
                detail: String(localized: "With an account, the weight, height, age and sex you type in About you are shared with your other Vita apps, and Vitaplate takes over what you changed there.")
            ),
        ]),
        WhatsNewRelease(version: "0.3.2", items: [
            WhatsNewItem(
                symbol: "wand.and.stars",
                title: String(localized: "About you fills itself in"),
                detail: String(localized: "With an account, Vitaplate takes your weight, height, age and sex from Quantivita or another Vita app. You can connect on About you before typing anything.")
            ),
            WhatsNewItem(
                symbol: "arrow.triangle.2.circlepath",
                title: String(localized: "One profile for your Vita apps"),
                detail: String(localized: "With an account, the weight, height, age and sex you type in About you are shared with your other Vita apps, and Vitaplate takes over what you changed there.")
            ),
        ]),
        WhatsNewRelease(version: "0.3.1", items: [
            WhatsNewItem(
                symbol: "arrow.triangle.2.circlepath",
                title: String(localized: "One profile for your Vita apps"),
                detail: String(localized: "With an account, the weight, height, age and sex you type in About you are shared with your other Vita apps, and Vitaplate takes over what you changed there.")
            ),
            WhatsNewItem(
                symbol: "scalemass",
                title: String(localized: "Where your weight comes from"),
                detail: String(localized: "Weight now tells you whether you typed it, or whether it comes from Apple Health, Quantivita or another Vita app.")
            ),
        ]),
        WhatsNewRelease(version: "0.2.0", items: [
            WhatsNewItem(
                symbol: "person.crop.circle",
                title: String(localized: "An account, if you want one"),
                detail: String(localized: "Sign in with Apple under Plan to keep your plan and logged days with your account. Without an account everything stays on your iPhone.")
            ),
            WhatsNewItem(
                symbol: "sparkles",
                title: String(localized: "Plan proposals"),
                detail: String(localized: "An assistant linked to your account can propose a plan. Nothing changes until you tap Use this plan.")
            ),
        ]),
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

    /// Returns the notes to show now, or nil. A brand-new install (Welcome not finished at
    /// launch and nothing recorded yet) and a version without notes are marked seen silently.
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
