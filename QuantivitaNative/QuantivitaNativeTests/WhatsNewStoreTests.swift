import XCTest
@testable import QuantivitaNative

final class WhatsNewStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "WhatsNewStoreTests"
    private let notes = [WhatsNewRelease(version: "9.1.0", items: [
        WhatsNewItem(symbol: "sparkles", title: "New", detail: "Something new")
    ])]

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func store(_ version: String) -> WhatsNewStore {
        WhatsNewStore(defaults: defaults, currentVersion: version, releases: notes)
    }

    func testExistingUserUpdatingSeesNotesOnce() {
        let store = store("9.1.0")
        XCTAssertEqual(store.pendingRelease(isReturningUser: true)?.version, "9.1.0")
        store.markSeen()
        XCTAssertNil(store.pendingRelease(isReturningUser: true))
    }

    func testFreshInstallIsMarkedSeenSilently() {
        let store = store("9.1.0")
        XCTAssertNil(store.pendingRelease(isReturningUser: false))
        XCTAssertEqual(store.lastSeenVersion, "9.1.0")
    }

    func testNextUpdateShowsAgainAfterPreviousWasSeen() {
        defaults.set("9.0.0", forKey: WhatsNewStore.lastSeenKey)
        XCTAssertEqual(store("9.1.0").pendingRelease(isReturningUser: false)?.version, "9.1.0")
    }

    func testVersionWithoutNotesShowsNothingAndIsRecorded() {
        defaults.set("9.0.0", forKey: WhatsNewStore.lastSeenKey)
        let store = store("9.2.0")
        XCTAssertNil(store.pendingRelease(isReturningUser: true))
        XCTAssertEqual(store.lastSeenVersion, "9.2.0")
    }

    func testCurrentAppVersionHasReleaseNotes() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        XCTAssertNotNil(WhatsNewCatalog.releases.first { $0.version == version }, "Add WhatsNewCatalog notes for \(version ?? "?")")
    }
}
