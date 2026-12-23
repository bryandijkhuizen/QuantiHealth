import XCTest
@testable import VitaplateNative

@MainActor
final class AccountTests: XCTestCase {
    /// Stands in for the server and remembers what it was sent.
    private final class Server: VitaplateServing, @unchecked Sendable {
        var plans: [RemotePlan?] = []
        var days: [[SyncDay]] = []
        var answers: [String] = []
        var waiting: PlanProposal?
        var failure: AccountError?
        var disconnected = false

        func signIn(identityToken: String, nonce: String) async throws -> AccountSession {
            if let failure { throw failure }
            return AccountSession(accountId: "qv_test", token: "t")
        }
        func proposal(_ session: AccountSession) async throws -> PlanProposal? { waiting }
        func send(plan: RemotePlan?, floor: Double?, _ session: AccountSession) async throws {
            if let failure { throw failure }
            plans.append(plan)
        }
        func send(days: [SyncDay], _ session: AccountSession) async throws { self.days.append(days) }
        func answer(_ proposalID: String, accept: Bool, _ session: AccountSession) async throws {
            if let failure { throw failure }
            answers.append("\(proposalID):\(accept)")
            waiting = nil
        }
        var remote = RemoteProfile()
        var sentFields: [[String: OutgoingField]] = []
        func profile(sending fields: [String: OutgoingField], _ session: AccountSession) async throws -> RemoteProfile {
            if let failure { throw failure }
            sentFields.append(fields)
            return remote
        }
        func disconnect(_ session: AccountSession) async throws { disconnected = true }
        /// One list per connection: what the server says before the connection ends, and how it ends.
        var connections: [(events: [String], end: AccountError?)] = []
        func events(_ session: AccountSession) -> AsyncThrowingStream<String, Error> {
            let next = connections.isEmpty ? (events: [String](), end: AccountError.signedOut) : connections.removeFirst()
            return AsyncThrowingStream { continuation in
                next.events.forEach { continuation.yield($0) }
                continuation.finish(throwing: next.end)
            }
        }
    }

    private final class Store: SessionStoring, @unchecked Sendable {
        var session: AccountSession?
        func load() -> AccountSession? { session }
        func save(_ session: AccountSession) { self.session = session }
        func delete() { session = nil }
    }

    private let plan = RemotePlan(PlanSettings(restDayMaximum: 2400, trainingExtra: 300, trainingDays: [.monday], proteinGrams: 160, fatGrams: 70))
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "AccountTests")
        defaults.removePersistentDomain(forName: "AccountTests")
    }

    private func entry(_ id: String) -> SyncEntry {
        SyncEntry(id: id, meal: "lunch", name: "Soup", amount: 300, unit: "ml", kcal: 120, protein: 6, carbs: 14, fat: 4, loggedAt: .now)
    }

    func testWithoutAnAccountNothingIsSent() async {
        let server = Server()
        let account = VitaplateAccount(server: server, store: Store(), defaults: defaults)
        await account.sync(days: ["2026-12-22": [entry("a")]], plan: plan, floor: 1850)
        XCTAssertFalse(account.isConnected)
        XCTAssertTrue(server.plans.isEmpty && server.days.isEmpty)
    }

    func testAfterSigningInThePlanAndDaysGoOnceAndOnlyChangesAfterThat() async {
        let server = Server(), store = Store()
        let account = VitaplateAccount(server: server, store: store, defaults: defaults)
        await account.signIn(identityToken: "apple")
        XCTAssertEqual(store.session?.accountId, "qv_test")

        let days = ["2026-12-22": [entry("a")]]
        await account.sync(days: days, plan: plan, floor: 1850)
        await account.sync(days: days, plan: plan, floor: 1850)
        XCTAssertEqual(server.plans.count, 1)
        XCTAssertEqual(server.days.count, 1)
        XCTAssertNotNil(account.lastSync)

        var changed = plan
        changed.restDayMaximum = 2300
        await account.sync(days: ["2026-12-22": [entry("a"), entry("b")]], plan: changed, floor: 1850)
        XCTAssertEqual(server.plans.last??.restDayMaximum, 2300)
        XCTAssertEqual(server.days.last?.first?.entries.count, 2)

        // A new launch remembers what was sent.
        let relaunched = VitaplateAccount(server: server, store: store, defaults: defaults)
        await relaunched.sync(days: ["2026-12-22": [entry("a"), entry("b")]], plan: changed, floor: 1850)
        XCTAssertEqual(server.plans.count, 2)
        XCTAssertEqual(server.days.count, 2)
    }

    func testAProposalShowsUpAndIsAnswered() async {
        let server = Server()
        server.waiting = PlanProposal(id: "p1", plan: plan, reason: "Slower pace.")
        let account = VitaplateAccount(server: server, store: Store(), defaults: defaults)
        await account.signIn(identityToken: "apple")
        await account.sync(days: [:], plan: nil, floor: nil)
        XCTAssertEqual(account.proposal?.id, "p1")

        let accepted = await account.answer(account.proposal!, accept: true)
        XCTAssertTrue(accepted)
        XCTAssertEqual(server.answers, ["p1:true"])
        XCTAssertNil(account.proposal)
    }

    func testAProposalThatWasAnsweredElsewhereJustDisappears() async {
        let server = Server()
        let proposal = PlanProposal(id: "p1", plan: plan, reason: "")
        server.waiting = proposal
        let account = VitaplateAccount(server: server, store: Store(), defaults: defaults)
        await account.signIn(identityToken: "apple")
        await account.sync(days: [:], plan: nil, floor: nil)
        server.failure = .server(409)
        let accepted = await account.answer(proposal, accept: false)
        XCTAssertFalse(accepted)
        XCTAssertNil(account.proposal)
        XCTAssertNil(account.problem)
    }

    func testAProblemIsSaidInWordsAndAnAccountRemovedElsewhereSignsOut() async {
        let server = Server(), store = Store()
        let account = VitaplateAccount(server: server, store: store, defaults: defaults)
        server.failure = .noConnection
        await account.signIn(identityToken: "apple")
        XCTAssertFalse(account.isConnected)
        XCTAssertNotNil(account.problem)

        server.failure = nil
        await account.signIn(identityToken: "apple")
        XCTAssertNil(account.problem)
        server.failure = .signedOut
        await account.sync(days: [:], plan: plan, floor: nil)
        XCTAssertFalse(account.isConnected)
        XCTAssertNil(store.session)
        XCTAssertNotNil(account.problem)
    }

    func testDisconnectRemovesTheServerDataAndForgetsWhatWasSent() async {
        let server = Server(), store = Store()
        let account = VitaplateAccount(server: server, store: store, defaults: defaults)
        await account.signIn(identityToken: "apple")
        await account.sync(days: ["2026-12-22": [entry("a")]], plan: plan, floor: nil)
        await account.disconnect()
        XCTAssertTrue(server.disconnected)
        XCTAssertFalse(account.isConnected)
        XCTAssertNil(store.session)

        // Connecting again sends everything again.
        await account.signIn(identityToken: "apple")
        await account.sync(days: ["2026-12-22": [entry("a")]], plan: plan, floor: nil)
        XCTAssertEqual(server.days.count, 2)
    }

    func testSharesTheProfileAndReturnsWhatIsNewerElsewhere() async {
        let server = Server()
        let store = Store()
        store.session = AccountSession(accountId: "qv_test", token: "t")
        let account = VitaplateAccount(server: server, store: store, defaults: defaults)
        let typed = Date(timeIntervalSince1970: 1_797_800_000)
        let mine = ShareableProfile(
            facts: PersonFacts(weightKg: 78, heightCm: 182, birthYear: 1994, sex: .male, activity: .light),
            weightDate: typed, weightFromHealth: false, sharing: ProfileSharing()
        )

        let unchanged = await account.share(mine, year: 2026)
        XCTAssertNil(unchanged)
        XCTAssertEqual(server.sentFields.last?.keys.sorted(), ["birthYear", "heightCm", "sex", "weightKg"])

        server.remote = RemoteProfile(fields: ["heightCm": RemoteField(value: "184", updatedAt: typed, by: "vitaskate", measuredAt: nil)])
        let next = await account.share(mine, year: 2026)
        XCTAssertEqual(next?.facts.heightCm, 184)
        XCTAssertEqual(account.shared, server.remote)

        // Without a profile nothing is sent, but the shared one is read for About you.
        let none = await account.share(nil, year: 2026)
        XCTAssertNil(none)
        XCTAssertEqual(server.sentFields.last, [:])

        server.failure = .noConnection
        let failed = await account.share(mine, year: 2026)
        XCTAssertNil(failed)
        XCTAssertNil(account.problem)

        await account.disconnect()
        XCTAssertNil(account.shared)
    }

    func testAChangeOnTheServerAsksForASyncAtOnce() async {
        let server = Server()
        let account = VitaplateAccount(server: server, store: Store(), defaults: defaults)
        await account.signIn(identityToken: "apple")
        server.connections = [
            // A proposal, a newer weight in Quantivita, and something of another Vita app.
            (events: [LiveRule.connected, "vitaplate", "quantivita", "vitaskate"], end: .noConnection),
            // After a lost connection everything is read once; then the account turns out to be gone.
            (events: [LiveRule.connected, "profile"], end: .signedOut),
        ]

        await account.listen(retryDelay: { _ in 0 })

        XCTAssertEqual(account.foodTick, 3)
        XCTAssertEqual(account.profileTick, 3)
        XCTAssertTrue(server.connections.isEmpty)
    }

    func testWithoutAnAccountNothingListens() async {
        let server = Server()
        server.connections = [(events: ["vitaplate"], end: nil)]
        let account = VitaplateAccount(server: server, store: Store(), defaults: defaults)

        await account.listen(retryDelay: { _ in 0 })

        XCTAssertEqual(account.foodTick, 0)
        XCTAssertEqual(server.connections.count, 1)
    }
}
