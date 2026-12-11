import XCTest
@testable import QuantivitaNative

final class MindMomentDeduplicatorTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private var end: Date { start.addingTimeInterval(5 * 60) }

    private func localSession(externalId: String) -> MindSession {
        MindSession(
            id: externalId, externalId: externalId, type: .calmDown, startedAt: start, endedAt: end,
            config: MindSessionConfig(type: .calmDown, duration: .fiveMin, sound: .silence, intervalBell: .off, recordWithWatch: true),
            heartRateStartBpm: 92, heartRateEndBpm: 74, heartRateAvgBpm: 80,
            guidedBreathCount: 27, savedToHealth: true, checkIn: nil
        )
    }

    func testAQuantivitaSampleMatchedToALocalSessionProducesExactlyOneMoment() {
        let sample = RawMindfulSample(uuid: UUID(), start: start, end: end, sourceBundleId: MindMomentDeduplicator.quantivitaBundleId, sourceName: "Quantivita", externalId: "ext-1")
        let moments = MindMomentDeduplicator.moments(samples: [sample], stateOfMind: [], localSessions: [localSession(externalId: "ext-1")])

        XCTAssertEqual(moments.count, 1)
        XCTAssertEqual(moments[0].source, .quantivita)
        XCTAssertEqual(moments[0].quantivitaHeartRateStart, 92)
        XCTAssertEqual(moments[0].quantivitaHeartRateEnd, 74)
    }

    func testALocalSessionNotYetReflectedInHealthKitStillAppearsOnce() {
        let moments = MindMomentDeduplicator.moments(samples: [], stateOfMind: [], localSessions: [localSession(externalId: "ext-2")])
        XCTAssertEqual(moments.count, 1)
        XCTAssertEqual(moments[0].id, "local-ext-2")
    }

    func testAnUnrelatedQuantivitaSampleAndLocalSessionDoNotMergeByCoincidence() {
        let sample = RawMindfulSample(uuid: UUID(), start: start, end: end, sourceBundleId: MindMomentDeduplicator.quantivitaBundleId, sourceName: "Quantivita", externalId: "ext-other")
        let moments = MindMomentDeduplicator.moments(samples: [sample], stateOfMind: [], localSessions: [localSession(externalId: "ext-2")])
        XCTAssertEqual(moments.count, 2) // different externalId — both the sample and the unmatched local session show.
    }

    func testAppleMindfulnessSourceIsRecognizedByName() {
        let sample = RawMindfulSample(uuid: UUID(), start: start, end: end, sourceBundleId: "com.apple.Health", sourceName: "Mindfulness", externalId: nil)
        let moments = MindMomentDeduplicator.moments(samples: [sample], stateOfMind: [], localSessions: [])
        XCTAssertEqual(moments.first?.source, .appleMindfulness)
    }

    func testAnUnknownThirdPartyAppIsLabeledByItsOwnSourceName() {
        let sample = RawMindfulSample(uuid: UUID(), start: start, end: end, sourceBundleId: "com.example.other", sourceName: "Calm", externalId: nil)
        let moments = MindMomentDeduplicator.moments(samples: [sample], stateOfMind: [], localSessions: [])
        XCTAssertEqual(moments.first?.source, .otherApp("Calm"))
    }

    func testStateOfMindEntriesBecomeTheirOwnMomentKind() {
        let entry = RawStateOfMindSample(uuid: UUID(), date: start, valence: 0.5, labels: ["Calm"])
        let moments = MindMomentDeduplicator.moments(samples: [], stateOfMind: [entry], localSessions: [])
        XCTAssertEqual(moments.count, 1)
        guard case .stateOfMind(let valence, let labels) = moments[0].kind else {
            return XCTFail("expected .stateOfMind kind")
        }
        XCTAssertEqual(valence, 0.5)
        XCTAssertEqual(labels, ["Calm"])
    }

    func testResultIsSortedNewestFirst() {
        let earlier = RawMindfulSample(uuid: UUID(), start: start, end: end, sourceBundleId: "x", sourceName: "x", externalId: nil)
        let later = RawMindfulSample(uuid: UUID(), start: start.addingTimeInterval(3600), end: end.addingTimeInterval(3600), sourceBundleId: "x", sourceName: "x", externalId: nil)
        let moments = MindMomentDeduplicator.moments(samples: [earlier, later], stateOfMind: [], localSessions: [])
        XCTAssertEqual(moments.first?.date, later.start)
    }
}
