import XCTest
@testable import VitaplateNative

final class ProfileShareRuleTests: XCTestCase {
    private let facts = PersonFacts(weightKg: 78, heightCm: 182, birthYear: 1994, sex: .male, activity: .light)
    private let monday = Date(timeIntervalSince1970: 1_797_800_000)
    private var tuesday: Date { monday.addingTimeInterval(86_400) }
    private var wednesday: Date { monday.addingTimeInterval(2 * 86_400) }

    private func profile(weightFromHealth: Bool = false, sharing: ProfileSharing = ProfileSharing()) -> ShareableProfile {
        ShareableProfile(facts: facts, weightDate: monday, weightFromHealth: weightFromHealth, sharing: sharing)
    }

    private func field(_ value: String?, at date: Date, by: String = "vitaskate", measured: Date? = nil) -> RemoteField {
        RemoteField(value: value, updatedAt: date, by: by, measuredAt: measured)
    }

    func testTypingStampsOnlyWhatChanged() {
        var changed = facts
        changed.weightKg = 77
        changed.activity = .high
        let next = ProfileShareRule.typing(changed, into: profile(weightFromHealth: true, sharing: ProfileSharing(fromVita: ["weightKg", "heightCm"])), now: tuesday)
        XCTAssertEqual(next.sharing.stamps, ["weightKg": tuesday])
        XCTAssertEqual(next.sharing.fromVita, ["heightCm"])
        XCTAssertEqual(next.weightDate, tuesday)
        XCTAssertFalse(next.weightFromHealth)
        XCTAssertEqual(next.facts.activity, .high)
    }

    func testOutgoingLeavesOutHealthWeightAndFactsFromOtherApps() {
        let all = ProfileShareRule.outgoing(profile(sharing: ProfileSharing(stamps: ["heightCm": tuesday])))
        XCTAssertEqual(Set(all.keys), ["weightKg", "heightCm", "birthYear", "sex"])
        XCTAssertEqual(all["weightKg"], OutgoingField(value: "78.0", updatedAt: monday, measuredAt: monday))
        XCTAssertEqual(all["heightCm"]?.updatedAt, tuesday)
        // Typed before sharing existed: fills a gap, never beats a dated value.
        XCTAssertEqual(all["sex"], OutgoingField(value: "male", updatedAt: ProfileShareRule.undated))

        let few = ProfileShareRule.outgoing(profile(weightFromHealth: true, sharing: ProfileSharing(fromVita: ["sex"])))
        XCTAssertEqual(Set(few.keys), ["heightCm", "birthYear"])
    }

    func testOutgoingEncodesNumbersAsNumbers() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(ProfileShareRule.outgoing(profile()))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        XCTAssertEqual(json["weightKg"]?["value"] as? Double, 78)
        XCTAssertEqual(json["birthYear"]?["value"] as? Int, 1994)
        XCTAssertEqual(json["sex"]?["value"] as? String, "male")
        XCTAssertNotNil(json["weightKg"]?["measuredAt"])
        XCTAssertNil(json["heightCm"]?["measuredAt"])
    }

    func testAdoptsWhatIsNewerElsewhere() {
        let remote = RemoteProfile(fields: [
            "weightKg": field("76.44", at: wednesday, measured: tuesday),
            "heightCm": field("183.0", at: tuesday),
            "birthYear": field("1993.0", at: tuesday, by: "vitaplate"),
        ])
        let next = ProfileShareRule.adopting(remote, into: profile(), year: 2026)
        XCTAssertEqual(next.facts.weightKg, 76.4)
        XCTAssertEqual(next.weightDate, tuesday)
        XCTAssertEqual(next.facts.heightCm, 183)
        XCTAssertEqual(next.facts.birthYear, 1993)
        XCTAssertEqual(next.facts.sex, .male)
        XCTAssertEqual(next.facts.activity, .light)
        // What this app set itself on another iPhone stays its own.
        XCTAssertEqual(next.sharing.fromVita, ["weightKg", "heightCm"])
        XCTAssertEqual(next.sharing.stamps["weightKg"], wednesday)
        // The adopted facts are not sent back.
        XCTAssertEqual(Set(ProfileShareRule.outgoing(next).keys), ["birthYear", "sex"])
        // A second time changes nothing.
        XCTAssertEqual(ProfileShareRule.adopting(remote, into: next, year: 2026), next)
    }

    func testKeepsWhatIsNewerHere() {
        let mine = profile(sharing: ProfileSharing(stamps: ["heightCm": wednesday]))
        let remote = RemoteProfile(fields: [
            "heightCm": field("170", at: tuesday),
            // Typed later, but measured before the weight known here.
            "weightKg": field("70", at: wednesday, measured: monday.addingTimeInterval(-60)),
        ])
        XCTAssertEqual(ProfileShareRule.adopting(remote, into: mine, year: 2026), mine)
    }

    func testLeavesAloneWhatItCannotCalculateWith() {
        let remote = RemoteProfile(fields: [
            "sex": field("other", at: wednesday),
            "heightCm": field("95", at: wednesday),
            "weightKg": field("25", at: wednesday),
            "birthYear": field("2020", at: wednesday),
            "name": field("Sam", at: wednesday),
        ])
        let mine = profile()
        XCTAssertEqual(ProfileShareRule.adopting(remote, into: mine, year: 2026), mine)
        // A cleared field elsewhere does not clear it here.
        XCTAssertEqual(ProfileShareRule.adopting(RemoteProfile(fields: ["heightCm": field(nil, at: wednesday)]), into: mine, year: 2026), mine)
    }

    func testTakesANewerWeightFromQuantivitaWithoutSharingItOn() {
        let remote = RemoteProfile(quantivitaWeightKg: 79.26, quantivitaWeightDate: tuesday)
        let next = ProfileShareRule.adopting(remote, into: profile(), year: 2026)
        XCTAssertEqual(next.facts.weightKg, 79.3)
        XCTAssertEqual(next.weightDate, tuesday)
        XCTAssertEqual(next.weightSource, .quantivita)
        XCTAssertNil(ProfileShareRule.outgoing(next)["weightKg"])
        // Typing a weight makes it this app's own again.
        var typed = next.facts
        typed.weightKg = 80
        XCTAssertEqual(ProfileShareRule.typing(typed, into: next, now: wednesday).weightSource, .typed)
        XCTAssertEqual(profile(weightFromHealth: true).weightSource, .appleHealth)
        XCTAssertEqual(profile(sharing: ProfileSharing(fromVita: ["weightKg"])).weightSource, .vitaApp)

        let older = RemoteProfile(quantivitaWeightKg: 90, quantivitaWeightDate: monday.addingTimeInterval(-60))
        XCTAssertEqual(ProfileShareRule.adopting(older, into: profile(), year: 2026).facts.weightKg, 78)
    }

    func testAFirstProfileKeepsPrefilledFactsWithTheirApp() {
        let remote = RemoteProfile(fields: [
            "heightCm": field("182.0", at: monday),
            "sex": field("female", at: monday),
            "weightKg": field("78", at: monday, measured: monday.addingTimeInterval(-3600)),
        ])
        let start = ProfileShareRule.starting(facts, prefilled: remote, now: tuesday)
        XCTAssertEqual(start.sharing.fromVita, ["heightCm", "weightKg"])
        XCTAssertEqual(start.weightDate, monday.addingTimeInterval(-3600))
        // Sex was changed while filling in, so it is typed here, now.
        XCTAssertEqual(start.sharing.stamps["sex"], tuesday)
        XCTAssertEqual(Set(ProfileShareRule.outgoing(start).keys), ["birthYear", "sex"])
        XCTAssertEqual(ProfileShareRule.starting(facts, prefilled: nil, now: tuesday).sharing.fromVita, [])
    }

    func testReadsTheServersAnswer() throws {
        let json = """
        {"fields":{"weightKg":{"value":76.4,"updatedAt":"2026-12-22T10:00:00.123Z","by":"vitaskate","measuredAt":"2026-12-21T07:30:00.000Z"},
        "sex":{"value":"other","updatedAt":"2026-12-22T10:00:00Z","by":"vitaskate"},
        "name":{"value":null,"updatedAt":"2026-12-22T10:00:00.000Z","by":"vitaskate"}},
        "quantivita":{"weightKg":77.1,"weightMeasuredAt":"2026-12-20T06:00:00.000Z","heightCm":182,"birthYear":1994,"biologicalSex":"male"}}
        """
        let remote = try VitaplateServer.remoteProfile(from: Data(json.utf8))
        XCTAssertEqual(remote.fields["weightKg"]?.value, "76.4")
        XCTAssertEqual(remote.fields["weightKg"]?.by, "vitaskate")
        XCTAssertEqual(remote.fields["weightKg"]?.measuredAt, VitaplateServer.date("2026-12-21T07:30:00Z"))
        XCTAssertEqual(remote.fields["sex"]?.value, "other")
        XCTAssertEqual(remote.fields.keys.contains("name"), true)
        XCTAssertNil(remote.fields["name"]?.value)
        XCTAssertEqual(remote.quantivitaWeightKg, 77.1)
        XCTAssertNotNil(remote.quantivitaWeightDate)
        XCTAssertEqual(try VitaplateServer.remoteProfile(from: Data(#"{"fields":{},"quantivita":null}"#.utf8)), RemoteProfile())
    }
}
