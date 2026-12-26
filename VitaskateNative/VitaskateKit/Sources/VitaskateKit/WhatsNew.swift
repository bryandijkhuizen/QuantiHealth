import Foundation

/// Eén regel op het scherm "What's new", dat één keer verschijnt na een update.
/// `title` en `detail` zijn de Engelse sleutels uit Localizable.strings; `icon` is een SVG-pad van 24 bij 24.
public struct WhatsNewItem: Equatable, Sendable {
    public let icon: String, title: String, detail: String
    public init(icon: String, title: String, detail: String) { self.icon = icon; self.title = title; self.detail = detail }
}

/// Wat er nieuw is in één versie (CFBundleShortVersionString).
public struct WhatsNewRelease: Equatable, Sendable {
    public let version: String
    public let items: [WhatsNewItem]
    public init(version: String, items: [WhatsNewItem]) { self.version = version; self.items = items }
}

/// In gewone taal wat er nieuw is, nieuwste eerst. Voeg een regel toe voor elke versie die naar
/// TestFlight of de App Store gaat; een versie zonder regel toont geen scherm.
public enum WhatsNewCatalog {
    public static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(version: "0.4.0", items: [
            WhatsNewItem(
                icon: "M12 3v12M7 8l5-5 5 5M5 15v4a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-4",
                title: "Your sessions on Strava",
                detail: "Connect Strava in Settings and every new session goes there by itself, as skating, with your route and one lap for every lap."
            ),
            WhatsNewItem(
                icon: "M8 6h8a6 6 0 0 1 0 12H8A6 6 0 0 1 8 6z",
                title: "A map for indoor rinks too",
                detail: "There is no GPS under a roof, so Vitaskate draws the rink where you skated, from your lap times. Set the direction per rink so it lies the right way round."
            ),
        ]),
        WhatsNewRelease(version: "0.3.3", items: [
            WhatsNewItem(
                icon: "M13 2L4 14h7l-1 8 9-12h-7l1-8z",
                title: "Changes arrive at once",
                detail: "With an account, a new weight in Quantivita or a session from another device now shows up while Vitaskate is open. No need to reopen the app."
            ),
            WhatsNewItem(
                icon: "M12 3v18M5 7h14M7 7l-3 7a3 3 0 0 0 6 0L7 7zM17 7l-3 7a3 3 0 0 0 6 0l-3-7z",
                title: "The newest weight wins",
                detail: "Between Quantivita and Apple Health, Vitaskate now shows the most recent measurement."
            ),
        ]),
        // 0.3.2 is de eerste versie die dit scherm toont, dus die vertelt wat er sinds 0.3.0 bij kwam.
        WhatsNewRelease(version: "0.3.2", items: profileAndSpeed),
        WhatsNewRelease(version: "0.3.0", items: profileAndSpeed),
    ]

    static let profileAndSpeed: [WhatsNewItem] = [
            WhatsNewItem(
                icon: "M12 12a4 4 0 1 0 0-8a4 4 0 0 0 0 8zM4 20c0-3.300 3.600-6 8-6s8 2.700 8 6",
                title: "Your profile",
                detail: "Add your name, photo and measurements. Apple Health can fill them in for you."
            ),
            WhatsNewItem(
                icon: "M4 12a8 8 0 0 1 14-5.300M20 4v4h-4M20 12a8 8 0 0 1-14 5.300M4 20v-4h4",
                title: "An account, if you want one",
                detail: "Sign in with Apple to keep your sessions and profile with your account. Without one everything stays on this iPhone."
            ),
            WhatsNewItem(
                icon: "M3 17l6-6 4 4 8-9M15 6h6v6",
                title: "Speed in Apple Health",
                detail: "Your average and top speed are now saved with each workout in Apple Health."
            ),
    ]
}

/// Bepaalt of het scherm "What's new" moet verschijnen en onthoudt dat het gezien is.
/// Eén keer per versie, en alleen voor wie de app al gebruikte vóór deze start.
public struct WhatsNewStore {
    public static let lastSeenKey = "whatsNew.lastSeenVersion"

    let defaults: UserDefaults, currentVersion: String, releases: [WhatsNewRelease]

    public init(defaults: UserDefaults = .standard,
                currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
                releases: [WhatsNewRelease] = WhatsNewCatalog.releases) {
        self.defaults = defaults; self.currentVersion = currentVersion; self.releases = releases
    }

    public var lastSeenVersion: String? { defaults.string(forKey: Self.lastSeenKey) }

    /// Wat er nu getoond moet worden, of nil. Een verse installatie (welkom nog niet doorlopen bij de start
    /// en nog niets onthouden) en een versie zonder regels gelden stil als gezien.
    public func pendingRelease(isReturningUser: Bool) -> WhatsNewRelease? {
        guard lastSeenVersion != currentVersion else { return nil }
        guard lastSeenVersion != nil || isReturningUser,
              let release = releases.first(where: { $0.version == currentVersion }), !release.items.isEmpty else {
            markSeen()
            return nil
        }
        return release
    }

    public func markSeen() { defaults.set(currentVersion, forKey: Self.lastSeenKey) }
}
