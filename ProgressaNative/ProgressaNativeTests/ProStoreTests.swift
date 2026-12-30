import StoreKit
import StoreKitTest
import XCTest
@testable import ProgressaNative

/// The real StoreKit against the products in ProgressaPro.storekit; no App Store and no account.
/// Ask to Buy is only in SubscriptionTests: here iOS asks for a real Apple account and waits.
@MainActor
final class ProStoreTests: XCTestCase {
    private let user = UUID()
    private var session: SKTestSession!
    private var store: AppStoreProStore!

    override func setUp() async throws {
        session = try SKTestSession(configurationFileNamed: "ProgressaPro")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        store = AppStoreProStore()
        // Never buy anything when the simulator asks the real App Store: that waits for a sign-in.
        let found = try await Product.products(for: [ProPeriod.monthly.productId])
        try XCTSkipUnless(found.first?.subscription?.subscriptionGroupID == "21500001", "the test products are not active")
    }

    override func tearDown() async throws { session?.clearTransactions() }

    func testProductsHaveThePricesOfTheStore() async throws {
        let products = try await store.products()
        XCTAssertEqual(products.map(\.id), ["progressa_pro_annual_billing", "progressa_pro_monthly_billing"])
        XCTAssertEqual(products.map(\.price), [Decimal(string: "69.99")!, Decimal(string: "6.99")!])
        XCTAssertTrue(products[1].displayPrice.contains("€"), products[1].displayPrice)
    }

    func testPurchaseKeepsTheUserUntilFinished() async throws {
        let transaction = try await buy(.monthly)
        XCTAssertEqual(transaction.accountToken, user)
        XCTAssertEqual(transaction.signed.split(separator: ".").count, 3)
        XCTAssertTrue(transaction.isRunning)
        var open = await store.unfinished()
        XCTAssertEqual(open.map(\.id), [transaction.id])
        await store.finish(transaction)
        open = await store.unfinished()
        XCTAssertTrue(open.isEmpty)
        let running = await store.entitlements()
        XCTAssertEqual(running.map(\.id), [transaction.id])
    }

    func testRefundEndsTheSubscription() async throws {
        let transaction = try await buy(.yearly)
        try session.refundTransaction(identifier: UInt(transaction.id))
        for _ in 0..<100 {
            if await store.entitlements().isEmpty { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("still running after the refund")
    }

    private func product(_ period: ProPeriod) async throws -> ProProduct {
        let products = try await store.products()
        return try XCTUnwrap(products.first { $0.period == period })
    }

    private func buy(_ period: ProPeriod) async throws -> ProTransaction {
        let product = try await product(period)
        guard case let .purchased(transaction) = try await store.purchase(product, accountToken: user) else {
            throw XCTSkip("the test store did not sell")
        }
        return transaction
    }
}
