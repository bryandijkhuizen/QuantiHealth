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

    func testPrefillPrefersAnotherAppThenQuantivitaThenAppleHealth() {
        let health = HealthSnapshot(weightKg: 81.04, weightDate: monday, heightCm: 180, birthYear: 1990, sex: .female)
        let remote = RemoteProfile(
            fields: ["heightCm": field("184", at: monday), "sex": field("other", at: monday)],
            quantivitaWeightKg: 77.86, quantivitaWeightDate: monday, quantivitaHeightCm: 182, quantivitaBirthYear: 1994, quantivitaSex: "Male"
        )
        let all = ProfileShareRule.prefill(shared: remote, health: health, year: 2026)
        XCTAssertEqual(all.weightKg, 77.9)
        XCTAssertEqual(all.heightCm, 184)
        XCTAssertEqual(all.age, 32)
        // 'other' cannot be used, so Quantivita's answer counts.
        XCTAssertEqual(all.sex, .male)

        let onlyHealth = ProfileShareRule.prefill(shared: nil, health: health, year: 2026)
        XCTAssertEqual(onlyHealth.weightKg, 81)
        XCTAssertEqual(onlyHealth.sex, .female)
        XCTAssertNil(ProfileShareRule.prefill(shared: nil, health: nil, year: 2026).heightCm)
        // A value outside what the app accepts is skipped for the next source.
        let odd = RemoteProfile(quantivitaHeightCm: 18, quantivitaBirthYear: 2024)
        XCTAssertEqual(ProfileShareRule.prefill(shared: odd, health: health, year: 2026).heightCm, 180)
        XCTAssertEqual(ProfileShareRule.prefill(shared: odd, health: health, year: 2026).age, 36)
    }

    func testFactsFilledInFromQuantivitaFollowItUntilTyped() {
        let remote = RemoteProfile(
            fields: ["heightCm": field("182", at: monday)],
            quantivitaWeightKg: 78, quantivitaWeightDate: monday, quantivitaHeightCm: 182, quantivitaBirthYear: 1994, quantivitaSex: "male"
        )
        let start = ProfileShareRule.starting(facts, prefilled: remote, now: tuesday)
        // Height matches the other app first; the rest is Quantivita's.
        XCTAssertEqual(start.sharing.fromVita, ["heightCm"])
        XCTAssertEqual(start.sharing.fromQuantivita, ["birthYear", "sex"])
        XCTAssertEqual(start.weightSource, .quantivita)
        XCTAssertEqual(start.weightDate, monday)
        XCTAssertEqual(ProfileShareRule.outgoing(start), [:])

        var changed = remote
        changed.quantivitaBirthYear = 1993
        changed.quantivitaHeightCm = 190
        let next = ProfileShareRule.adopting(changed, into: start, year: 2026)
        XCTAssertEqual(next.facts.birthYear, 1993)
        // Height came from the other app, so Quantivita does not move it.
        XCTAssertEqual(next.facts.heightCm, 182)

        var typed = next.facts
        typed.birthYear = 1992
        let mine = ProfileShareRule.typing(typed, into: next, now: wednesday)
        XCTAssertEqual(mine.sharing.fromQuantivita, ["sex"])
        XCTAssertEqual(ProfileShareRule.adopting(changed, into: mine, year: 2026).facts.birthYear, 1992)
        XCTAssertEqual(Set(ProfileShareRule.outgoing(mine).keys), ["birthYear"])
    }

    func testQuantivitaWinsFromAProfileThatWasThereBeforeTheAccount() {
        let quantivita = RemoteProfile(quantivitaHeightCm: 190, quantivitaBirthYear: 1980, quantivitaSex: "female")
        // Nothing here has a moment: it was typed before sharing existed.
        let next = ProfileShareRule.adopting(quantivita, into: profile(), year: 2026)
        XCTAssertEqual(next.facts.heightCm, 190)
        XCTAssertEqual(next.facts.birthYear, 1980)
        XCTAssertEqual(next.facts.sex, .female)
        XCTAssertEqual(next.facts.weightKg, 78)
        XCTAssertEqual(next.sharing.fromQuantivita, ["heightCm", "birthYear", "sex"])
        // Taken facts are not sent on as typed here.
        XCTAssertEqual(Set(ProfileShareRule.outgoing(next).keys), ["weightKg"])
        XCTAssertEqual(ProfileShareRule.adopting(quantivita, into: next, year: 2026), next)

        // What was typed since the account, here or in another Vita app, stays.
        let dated = profile(sharing: ProfileSharing(stamps: ["heightCm": tuesday, "sex": tuesday], fromVita: ["sex"]))
        let kept = ProfileShareRule.adopting(quantivita, into: dated, year: 2026)
        XCTAssertEqual(kept.facts.heightCm, 182)
        XCTAssertEqual(kept.facts.sex, .male)
        XCTAssertEqual(kept.facts.birthYear, 1980)
        // Quantivita knowing nothing changes nothing.
        XCTAssertEqual(ProfileShareRule.adopting(RemoteProfile(), into: profile(), year: 2026), profile())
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
        XCTAssertEqual(remote.quantivitaHeightCm, 182)
        XCTAssertEqual(remote.quantivitaBirthYear, 1994)
        XCTAssertEqual(remote.quantivitaSex, "male")
        // One odd value does not lose the rest.
        let odd = try VitaplateServer.remoteProfile(from: Data(#"{"fields":{},"quantivita":{"weightKg":"?","heightCm":181,"birthYear":1990.0}}"#.utf8))
        XCTAssertNil(odd.quantivitaWeightKg)
        XCTAssertEqual(odd.quantivitaHeightCm, 181)
        XCTAssertEqual(odd.quantivitaBirthYear, 1990)
        XCTAssertEqual(try VitaplateServer.remoteProfile(from: Data(#"{"fields":{},"quantivita":null}"#.utf8)), RemoteProfile())
    }
}
