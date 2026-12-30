import SwiftUI
import XCTest
@testable import ProgressaNative

@MainActor
final class AdTests: XCTestCase {
    private let google = FakeAds()

    // MARK: Who sees ads

    func testProSeesNothingAndAsksNothing() async {
        let pro = ProPreview.makeModel("yearly")
        await pro.refresh()
        XCTAssertTrue(pro.isPro)
        let slot = await load { pro.isKnownFree }
        await AdModel(service: google).checkConsent { pro.isKnownFree }
        XCTAssertNil(slot.banner)
        XCTAssertEqual(google.calls, [])
    }

    func testNothingWhileProIsStillLoading() async {
        let pro = ProPreview.makeModel("free")
        XCTAssertEqual(pro.access, .checking)
        let slot = await load { pro.isKnownFree }
        XCTAssertNil(slot.banner)
        XCTAssertEqual(google.calls, [])
    }

    func testNothingWhenTheServerCouldNotSayWhoHasPro() async {
        let pro = ProPreview.makeModel("offline")
        await pro.refresh()
        XCTAssertEqual(pro.access, .free)
        let slot = await load { pro.isKnownFree }
        XCTAssertNil(slot.banner)
        XCTAssertEqual(google.calls, [])
    }

    func testWithoutProAsksConsentFirstAndThenShowsTheAd() async {
        let pro = ProPreview.makeModel("free")
        await pro.refresh()
        let slot = await load { pro.isKnownFree }
        XCTAssertNotNil(slot.banner)
        XCTAssertEqual(google.calls, ["source", "update", "ask", "start", "load \(AdPlacement.testUnitId)"])
    }

    func testProDuringTheConsentMessageStopsEverythingAfterIt() async {
        var isFree = true
        google.onAsk = { isFree = false }
        let slot = await load { isFree }
        XCTAssertNil(slot.banner)
        XCTAssertEqual(google.calls, ["source", "update", "ask"])
    }

    func testBannerGoesAwayWithPro() async {
        var isFree = true
        let ads = AdModel(service: google), slot = AdSlot(.stats)
        slot.isOnScreen = true
        await slot.load(from: ads, width: 320) { isFree }
        XCTAssertNotNil(slot.banner)
        isFree = false
        await slot.load(from: ads, width: 320) { isFree }
        XCTAssertNil(slot.banner)
    }

    func testNoConsentMessageOnceTheScreenIsGone() async {
        let slot = AdSlot(.stats)
        google.onUpdate = { slot.isOnScreen = false }
        slot.isOnScreen = true
        await slot.load(from: AdModel(service: google), width: 320) { true }
        XCTAssertEqual(google.calls, ["source", "update"])
    }

    // MARK: Consent

    func testNoConsentMeansNoAd() async {
        google.canRequestAds = false
        let slot = await load { true }
        XCTAssertNil(slot.banner)
        XCTAssertEqual(google.calls, ["source", "update", "ask"])
    }

    func testFailedUpdateUsesTheLastAnswerAndIsTriedAgain() async {
        google.updateFails = true
        google.canRequestAds = false
        let ads = AdModel(service: google)
        let nobody = await ads.banner(for: .stats, width: 320) { true }
        XCTAssertNil(nobody)
        google.canRequestAds = true
        let last = await ads.banner(for: .stats, width: 320) { true }
        XCTAssertNotNil(last)
        google.updateFails = false
        google.calls = []
        _ = await ads.banner(for: .stats, width: 320) { true }
        XCTAssertEqual(google.calls, ["update", "ask", "load \(AdPlacement.testUnitId)"])
    }

    func testAsksOnceForSeveralScreensAtTheSameTime() async {
        let ads = AdModel(service: google)
        async let one = ads.banner(for: .stats, width: 320) { true }
        async let two = ads.banner(for: .appearance, width: 320) { true }
        _ = await (one, two)
        XCTAssertEqual(google.calls.filter { ["update", "ask", "start"].contains($0) }, ["update", "ask", "start"])
    }

    func testSettingsButtonOnlyWhereItIsRequiredAndWithoutTheMessage() async {
        let ads = AdModel(service: google)
        await ads.checkConsent { true }
        XCTAssertFalse(ads.canChangeConsent)
        google.canChangeConsent = true
        await ads.checkConsent { true }
        XCTAssertTrue(ads.canChangeConsent)
        XCTAssertEqual(google.calls, ["update"])
        google.changeFails = true
        await ads.changeConsent()
        XCTAssertNotNil(ads.notice)
    }

    // MARK: No gap

    func testFailedAdLeavesNoGapAndIsTriedAgain() async {
        google.loadFails = true
        let ads = AdModel(service: google), slot = AdSlot(.stats)
        slot.isOnScreen = true
        await slot.load(from: ads, width: 320) { true }
        XCTAssertNil(slot.banner)
        XCTAssertEqual(height(of: AdCard(slot: slot)), 0)
        google.loadFails = false
        await slot.load(from: ads, width: 320) { true }
        XCTAssertGreaterThan(height(of: AdCard(slot: slot)), 50)
    }

    // MARK: Real or test ads

    func testOnlyTheAppStoreVersionUsesRealAds() async {
        let live = AdPlacement.allCases.compactMap { $0.unitId(for: .live) }
        XCTAssertEqual(Set(live).count, AdPlacement.allCases.count)
        XCTAssertTrue(live.allSatisfy { $0.hasPrefix("ca-app-pub-6202435807156605/") })
        XCTAssertTrue(AdPlacement.allCases.allSatisfy { $0.unitId(for: .test) == AdPlacement.testUnitId })
        let source = await GoogleAdService().source()
        XCTAssertEqual(source, .test)
    }

    func testUnknownVersionGetsNoAdsAndAsksNothing() async {
        google.origin = .unknown
        let slot = await load { true }
        XCTAssertNil(slot.banner)
        XCTAssertEqual(google.calls, ["source"])
    }

    func testAppIdIsInInfoPlistAndThereIsNoTrackingQuestion() {
        let info = Bundle(for: AdModel.self).infoDictionary
        XCTAssertEqual(info?["GADApplicationIdentifier"] as? String, "ca-app-pub-6202435807156605~2441602483")
        XCTAssertNil(info?["NSUserTrackingUsageDescription"])
        XCTAssertEqual(info?["GADDelayInitialization"] as? Bool, true, "without it Google's code looks up www.google.com at every start, also with Pro")
    }

    private func load(isAllowed: @escaping () -> Bool) async -> AdSlot {
        let slot = AdSlot(.stats)
        slot.isOnScreen = true
        await slot.load(from: AdModel(service: google), width: 320, isAllowed: isAllowed)
        return slot
    }

    private func height(of view: some View) -> CGFloat {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 375, height: 1000)).height
    }
}

@MainActor
private final class FakeAds: AdServing {
    var calls: [String] = []
    var origin = AdSource.test
    var canRequestAds = true
    var canChangeConsent = false
    var updateFails = false, loadFails = false, changeFails = false
    var onUpdate: () -> Void = {}, onAsk: () -> Void = {}

    func source() async -> AdSource { calls.append("source"); return origin }
    func updateConsent() async throws { calls.append("update"); await Task.yield(); onUpdate(); if updateFails { throw URLError(.notConnectedToInternet) } }
    func askConsentIfRequired() async throws { calls.append("ask"); await Task.yield(); onAsk() }
    func changeConsent() async throws { if changeFails { throw URLError(.notConnectedToInternet) } }
    func start() { calls.append("start") }
    func loadBanner(unitId: String, width: CGFloat) async throws -> AdBanner {
        calls.append("load \(unitId)")
        if loadFails { throw URLError(.badServerResponse) }
        return AdBanner(view: UIView(), size: CGSize(width: width, height: 50))
    }
}
