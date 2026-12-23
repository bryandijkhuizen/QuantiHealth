import XCTest
@testable import VitaplateNative

final class LiveRuleTests: XCTestCase {
    func testOnlyALineWithDataIsAnEvent() {
        XCTAssertEqual(LiveRule.event(in: "data: vitaplate"), "vitaplate")
        XCTAssertEqual(LiveRule.event(in: "data:profile"), "profile")
        XCTAssertNil(LiveRule.event(in: ": still here"))
        XCTAssertNil(LiveRule.event(in: ": connected"))
        XCTAssertNil(LiveRule.event(in: "data: "))
        XCTAssertNil(LiveRule.event(in: ""))
    }

    func testAnEventSyncsOnlyWhatItIsAbout() {
        XCTAssertEqual(LiveRule.parts(for: "vitaplate", reconnected: false), [.food])
        XCTAssertEqual(LiveRule.parts(for: "profile", reconnected: false), [.profile])
        XCTAssertEqual(LiveRule.parts(for: "quantivita", reconnected: true), [.profile])
        XCTAssertEqual(LiveRule.parts(for: "vitaskate", reconnected: false), [])
    }

    func testAfterALostConnectionEverythingIsReadOnce() {
        XCTAssertEqual(LiveRule.parts(for: LiveRule.connected, reconnected: false), [])
        XCTAssertEqual(LiveRule.parts(for: LiveRule.connected, reconnected: true), [.food, .profile])
    }

    func testTheWaitDoublesUpToAMinute() {
        XCTAssertEqual([1, 2, 3, 4, 5, 6, 20].map(LiveRule.retryDelay), [2, 4, 8, 16, 32, 60, 60])
    }
}
