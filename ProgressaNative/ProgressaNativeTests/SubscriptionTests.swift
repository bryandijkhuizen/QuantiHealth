import XCTest
@testable import ProgressaNative

@MainActor
final class SubscriptionTests: XCTestCase {
    private let anna = "0b6f3a52-6c1e-4a53-9f0e-2f4f5b1c7a01", ben = "7d0f8f0e-31cb-4c0b-8a4e-5f6c1f2d3b02"
    private let store = FakeStore(), server = FakeServer()
    private var defaults: UserDefaults!
    private var signedIn: String?
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        defaults = UserDefaults(suiteName: "subscription-tests")
        defaults.removePersistentDomain(forName: "subscription-tests")
    }

    // MARK: The server decides

    func testManualProNeedsNoPurchase() async {
        server.answers = [.pro(provider: "manual")]
        let model = await signIn(anna)
        XCTAssertTrue(model.isPro)
        XCTAssertFalse(model.canManage)
        XCTAssertTrue(server.presented.isEmpty)
    }

    func testAnswerWithoutProIsFreeAlsoAfterStatus200() async {
        store.open = [transaction(1, anna)]; store.running = store.open
        server.presentation = .success(.free)
        let model = await signIn(anna)
        XCTAssertEqual(model.access, .free)
        XCTAssertEqual(store.finished, [1])
    }

    func testPurchaseCarriesTheUserAndIsFinishedAfterTheServerHasIt() async throws {
        let model = await signIn(anna)
        store.outcome = .purchased(transaction(7, anna))
        server.presentation = .success(.pro()); server.answers = [.pro()]
        await model.purchase(product)
        XCTAssertEqual(store.boughtFor, UUID(uuidString: anna))
        XCTAssertEqual(server.presented, ["signed-7"])
        XCTAssertEqual(store.finished, [7])
        XCTAssertTrue(model.isPro && model.isConfirmed && model.canManage)
        XCTAssertNil(model.notice)
    }

    func testFinishesAfterAFinalAnswerAndKeepsOtherwise() async {
        for (status, finishes) in [(200, true), (400, true), (409, true), (401, false), (429, false), (500, false), (503, false)] {
            store.reset(); store.open = [transaction(3, anna)]
            server.presentation = status == 200 ? .success(.pro()) : [400, 409].contains(status)
                ? .failure(PurchaseRefusal(code: "transaction_expired", message: "Ended")) : .failure(ProgressaClientError.server(status, ""))
            _ = await signIn(anna)
            XCTAssertEqual(store.finished, finishes ? [3] : [], "status \(status)")
        }
    }

    func testKeptPurchaseIsSentAgain() async {
        store.open = [transaction(3, anna)]; store.running = store.open
        server.presentation = .failure(ProgressaClientError.server(503, ""))
        let model = await signIn(anna)
        XCTAssertTrue(model.isPro, "paid, and the server could not say no")
        XCTAssertFalse(model.isConfirmed)
        server.presentation = .success(.pro()); server.answers = [.pro()]
        await model.refresh()
        XCTAssertEqual(server.presented, ["signed-3", "signed-3"])
        XCTAssertEqual(store.finished, [3])
        XCTAssertTrue(model.isPro && model.isConfirmed)
    }

    func testRefusedPurchaseIsNotSentAgainUntilRestore() async {
        store.running = [transaction(4, nil)]
        server.presentation = .failure(PurchaseRefusal(code: "transaction_other_user", message: "Other"))
        let model = await signIn(anna)
        await model.refresh()
        XCTAssertEqual(server.presented.count, 1)
        XCTAssertEqual(model.access, .free)
        XCTAssertTrue(model.isUsedByOtherAccount)
        await model.restore()
        XCTAssertEqual(server.presented.count, 2)
        XCTAssertEqual(model.notice, SubscriptionModel.otherAccount)
    }

    func testPurchaseFromVersion162IsOfferedToTheServer() async {
        store.running = [transaction(5, nil)]
        server.presentation = .success(.pro())
        let model = await signIn(anna)
        XCTAssertEqual(server.presented, ["signed-5"])
        XCTAssertTrue(model.isPro)
    }

    // MARK: More users on one phone

    func testPurchaseOfSomeoneElseIsKeptForThem() async {
        store.open = [transaction(6, anna)]; store.running = store.open
        let model = await signIn(ben)
        XCTAssertTrue(server.presented.isEmpty)
        XCTAssertTrue(store.finished.isEmpty)
        XCTAssertEqual(model.access, .free)
        XCTAssertTrue(model.isUsedByOtherAccount)

        server.presentation = .success(.pro()); server.answers = [.pro()]
        signedIn = anna; model.open(userId: anna)
        XCTAssertFalse(model.isPro)
        await model.refresh()
        XCTAssertEqual(server.presented, ["signed-6"])
        XCTAssertTrue(model.isPro)

        server.answers = [.free]
        signedIn = ben; model.open(userId: ben)
        XCTAssertFalse(model.isPro, "nobody keeps the Pro of the previous user")
        await model.refresh()
        XCTAssertEqual(model.access, .free)
    }

    func testOfflineTheOldPurchaseOnlyCountsForWhoClaimedIt() async {
        store.running = [transaction(8, nil)]
        server.presentation = .success(.pro())
        let model = await signIn(anna)
        XCTAssertTrue(model.isPro)
        server.isOffline = true
        signedIn = ben; model.open(userId: ben)
        await model.refresh()
        XCTAssertEqual(model.access, .free)
    }

    func testNothingHappensSignedOut() async {
        store.open = [transaction(1, anna)]
        let model = makeModel()
        await model.refresh()
        XCTAssertTrue(server.presented.isEmpty && store.finished.isEmpty)
    }

    // MARK: Offline

    func testOfflineARunningPurchaseOfThisUserGivesAccess() async {
        server.isOffline = true
        store.running = [transaction(9, anna)]
        let mine = await signIn(anna)
        XCTAssertTrue(mine.isPro)
        let other = await signIn(ben)
        XCTAssertEqual(other.access, .free)
    }

    func testOfflineTheLastStatusCounts() async {
        server.answers = [.pro(provider: "manual", end: clock.addingTimeInterval(10 * 86_400), renews: false)]
        _ = await signIn(anna)
        server.isOffline = true
        var model = await signIn(anna)
        XCTAssertTrue(model.isPro)
        XCTAssertFalse(model.isConfirmed)
        clock.addTimeInterval(11 * 86_400)
        model = await signIn(anna)
        XCTAssertEqual(model.access, .free)
    }

    func testGraceAfterTheLastKnownDay() {
        func still(_ days: Double, renews: Bool?, end: Date?) -> Bool {
            let value = ProgressaSubscription(isPro: true, provider: "apple", currentPeriodEnd: end, willRenew: renews)
            return StoredSubscription(subscription: value, checkedAt: clock).isStillPro(at: clock.addingTimeInterval(days * 86_400))
        }
        XCTAssertTrue(still(6, renews: true, end: clock)); XCTAssertFalse(still(8, renews: true, end: clock))
        XCTAssertTrue(still(6, renews: nil, end: clock)); XCTAssertFalse(still(1, renews: false, end: clock))
        XCTAssertTrue(still(29, renews: nil, end: nil)); XCTAssertFalse(still(31, renews: nil, end: nil))
    }

    func testServerTakesProAwayAlsoWithAPurchaseOnThePhone() async {
        server.answers = [.pro()]
        let model = await signIn(anna)
        XCTAssertTrue(model.isPro)
        store.running = [transaction(2, anna)]
        server.answers = [.free]; server.presentation = .failure(PurchaseRefusal(code: "transaction_revoked", message: "Refunded"))
        await model.refresh()
        XCTAssertEqual(model.access, .free)
    }

    // MARK: Approval and purchases outside the app

    func testPendingPurchaseWaitsAndArrivesLater() async {
        let model = await signIn(anna)
        model.start()
        store.outcome = .waitingForApproval
        await model.purchase(product)
        XCTAssertTrue(model.isWaitingForApproval)
        XCTAssertEqual(model.access, .free)
        let restarted = await signIn(anna)
        XCTAssertTrue(restarted.isWaitingForApproval, "also after a new start")

        server.presentation = .success(.pro()); server.answers = [.pro()]
        store.send(transaction(11, anna))
        await wait { model.isPro }
        XCTAssertFalse(model.isWaitingForApproval)
        XCTAssertEqual(store.finished, [11])
    }

    func testCancelledPurchaseSaysNothing() async {
        let model = await signIn(anna)
        store.outcome = .cancelled
        await model.purchase(product)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.access, .free)
    }

    func testRestoreWithoutAPurchaseSaysSo() async {
        let model = await signIn(anna)
        await model.restore()
        XCTAssertEqual(model.notice, "This Apple account has no running Progressa Pro subscription.")
    }

    // MARK: Prices and texts

    func testYearlySavingComesFromThePrices() {
        XCTAssertEqual(ProProduct.yearlySaving(products(month: "6.99", year: "69.99")), 16)
        XCTAssertNil(ProProduct.yearlySaving(products(month: "5", year: "60")))
        XCTAssertNil(ProProduct.yearlySaving([product]))
    }

    func testStatusText() {
        let end = clock.addingTimeInterval(86_400), day = end.formatted(date: .long, time: .omitted)
        func text(_ provider: String, _ end: Date?, _ renews: Bool?) -> String {
            ProStatus.text(ProgressaSubscription(isPro: true, provider: provider, billingPeriod: provider == "apple" ? "yearly" : nil, currentPeriodEnd: end, willRenew: renews), now: clock)
        }
        XCTAssertEqual(text("apple", end, true), "Yearly, renews on \(day)")
        XCTAssertEqual(text("apple", end, false), "Yearly, ends on \(day)")
        XCTAssertEqual(text("apple", end, nil), "Yearly, paid until \(day)")
        XCTAssertEqual(text("manual", end, false), "Added to your account until \(day)")
        XCTAssertEqual(text("manual", .distantFuture, false), "Added to your account")
    }

    // MARK: The contract with the server

    func testRequestsAndAnswers() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SubscriptionURLProtocol.self]
        let service = SubscriptionService(baseURL: URL(string: "https://server.test")!, urlSession: URLSession(configuration: configuration))
        let session = ProgressaSession(accessToken: "access", refreshToken: "", userId: anna, expiresAt: .distantFuture)

        SubscriptionURLProtocol.reply = (200, #"{"isPro":true,"tier":"pro","provider":"apple","billingPeriod":"yearly","currentPeriodEnd":"2027-12-30T10:00:00.000Z","willRenew":null}"#)
        let value = try await service.subscription(session: session)
        XCTAssertEqual(value.billingPeriod, "yearly")
        XCTAssertNil(value.willRenew)
        XCTAssertEqual(value.currentPeriodEnd, ISO8601DateFormatter().date(from: "2027-12-30T10:00:00Z"))
        XCTAssertEqual(SubscriptionURLProtocol.last?.url?.absoluteString, "https://server.test/api/progressa/subscription")
        XCTAssertEqual(SubscriptionURLProtocol.last?.value(forHTTPHeaderField: "authorization"), "Bearer access")

        SubscriptionURLProtocol.reply = (200, #"{"isPro":false,"tier":"free","provider":null,"billingPeriod":null,"currentPeriodEnd":null,"willRenew":false}"#)
        let free = try await service.present(signedTransaction: "a.b.c", session: session)
        XCTAssertFalse(free.isPro)
        XCTAssertEqual(SubscriptionURLProtocol.last?.httpMethod, "POST")
        XCTAssertEqual(SubscriptionURLProtocol.body, #"{"signedTransaction":"a.b.c"}"#)

        SubscriptionURLProtocol.reply = (409, #"{"error":"This subscription has ended.","code":"transaction_expired"}"#)
        do { _ = try await service.present(signedTransaction: "x", session: session); XCTFail("expected a refusal") }
        catch { XCTAssertEqual(error as? PurchaseRefusal, PurchaseRefusal(code: "transaction_expired", message: "This subscription has ended.")) }

        SubscriptionURLProtocol.reply = (503, "{}")
        do { _ = try await service.present(signedTransaction: "x", session: session); XCTFail("expected an error") }
        catch { XCTAssertNil(error as? PurchaseRefusal) }
    }

    // MARK: Helpers

    private var product: ProProduct { products(month: "6.99", year: "69.99")[1] }

    private func products(month: String, year: String) -> [ProProduct] {
        [ProProduct(period: .yearly, price: Decimal(string: year)!, displayPrice: year), ProProduct(period: .monthly, price: Decimal(string: month)!, displayPrice: month)]
    }

    private func transaction(_ id: UInt64, _ user: String?) -> ProTransaction {
        ProTransaction(id: id, originalId: id, productId: ProPeriod.monthly.productId, accountToken: user.flatMap(UUID.init(uuidString:)), signed: "signed-\(id)")
    }

    private func makeModel() -> SubscriptionModel {
        let model = SubscriptionModel(store: store, service: server, memory: SubscriptionMemory(defaults: defaults), now: { [unowned self] in clock })
        model.session = { [unowned self] _ in
            signedIn.map { ProgressaSession(accessToken: "", refreshToken: "", userId: $0, expiresAt: .distantFuture) }
        }
        return model
    }

    /// A new start of the app with this user.
    private func signIn(_ user: String) async -> SubscriptionModel {
        signedIn = user
        let model = makeModel()
        model.open(userId: user)
        await model.refresh()
        return model
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition())
    }
}

private extension ProgressaSubscription {
    static let free = ProgressaSubscription(isPro: false, tier: "free", willRenew: false)
    static func pro(provider: String = "apple", end: Date? = .distantFuture, renews: Bool? = true) -> ProgressaSubscription {
        ProgressaSubscription(isPro: true, tier: "pro", provider: provider, billingPeriod: provider == "apple" ? "monthly" : nil, currentPeriodEnd: end, willRenew: renews)
    }
}

@MainActor
private final class FakeStore: ProStoring {
    var open: [ProTransaction] = [], running: [ProTransaction] = []
    var outcome = ProPurchaseOutcome.cancelled
    private(set) var finished: [UInt64] = []
    private(set) var boughtFor: UUID?
    private var continuation: AsyncStream<ProTransaction>.Continuation?

    nonisolated init() {}

    func reset() { open = []; running = []; finished = [] }
    func send(_ transaction: ProTransaction) { continuation?.yield(transaction) }

    func products() async throws -> [ProProduct] { [] }
    func purchase(_ product: ProProduct, accountToken: UUID) async throws -> ProPurchaseOutcome { boughtFor = accountToken; return outcome }
    func entitlements() async -> [ProTransaction] { running }
    func unfinished() async -> [ProTransaction] { open }
    func updates() -> AsyncStream<ProTransaction> { AsyncStream { continuation = $0 } }
    func purchaseIntents() -> AsyncStream<ProPeriod> { AsyncStream { $0.finish() } }
    func finish(_ transaction: ProTransaction) async { finished.append(transaction.id); open.removeAll { $0.id == transaction.id } }
    func sync() async throws -> Bool { true }
}

private final class FakeServer: SubscriptionServing {
    /// One per question; the last one stays.
    var answers: [ProgressaSubscription] = [.free]
    var presentation: Result<ProgressaSubscription, Error> = .success(.free)
    var isOffline = false
    private(set) var presented: [String] = []

    func subscription(session: ProgressaSession) async throws -> ProgressaSubscription {
        if isOffline { throw URLError(.notConnectedToInternet) }
        return answers.count > 1 ? answers.removeFirst() : answers[0]
    }
    func present(signedTransaction: String, session: ProgressaSession) async throws -> ProgressaSubscription {
        if isOffline { throw URLError(.notConnectedToInternet) }
        presented.append(signedTransaction)
        return try presentation.get()
    }
}

private final class SubscriptionURLProtocol: URLProtocol {
    static var reply = (200, "{}")
    static var last: URLRequest?
    static var body: String?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.last = request
        Self.body = request.httpBodyStream.map { stream in
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = stream.read(&bytes, maxLength: bytes.count)
            return String(decoding: bytes.prefix(max(0, count)), as: UTF8.self)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.reply.0, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
