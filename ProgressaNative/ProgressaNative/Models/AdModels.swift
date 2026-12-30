import Foundation

/// The places with a banner, the same as in version 1.6.2. The AdMob ids of the app live here; the id
/// of the app itself has to be in Info.plist (`GADApplicationIdentifier`). They are not secrets.
/// Version 1.6.2 also had `settings.units.top` (5975837940), on a Units screen this app does not have.
enum AdPlacement: String, CaseIterable {
    case exercises = "settings.exercises.top"
    case appearance = "settings.appearance.top"
    case stats = "stats.below_progress"
    case strengthProgress = "stats.progress.detail"

    /// Google's own banner for testing: it never earns anything, and tapping it is allowed.
    static let testUnitId = "ca-app-pub-3940256099942544/2435281174"

    private var liveUnitId: String {
        switch self {
        case .exercises: "ca-app-pub-6202435807156605/3541246292"
        case .appearance: "ca-app-pub-6202435807156605/4527024901"
        case .stats: "ca-app-pub-6202435807156605/3213943232"
        case .strengthProgress: "ca-app-pub-6202435807156605/2228164626"
        }
    }

    /// nil when no ad may be asked for.
    func unitId(for source: AdSource) -> String? {
        switch source {
        case .live: liveUnitId
        case .test: Self.testUnitId
        case .unknown: nil
        }
    }
}

/// Real ads only in the version from the App Store. `unknown` is a version we could not place: no ads.
enum AdSource: Equatable { case live, test, unknown }
