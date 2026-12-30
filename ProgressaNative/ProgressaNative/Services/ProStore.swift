import Foundation
import StoreKit

/// A Progressa Pro purchase that Apple signed and StoreKit verified.
struct ProTransaction: Equatable, Identifiable {
    var id: UInt64
    var originalId: UInt64
    var productId: String
    /// The Progressa user who bought it; nil for purchases from version 1.6.2.
    var accountToken: UUID?
    var signed: String
    /// Paid, not refunded and not replaced by another plan.
    var isRunning = true
}

enum ProPurchaseOutcome: Equatable { case purchased(ProTransaction), unverified, waitingForApproval, cancelled }

@MainActor
protocol ProStoring {
    func products() async throws -> [ProProduct]
    func purchase(_ product: ProProduct, accountToken: UUID) async throws -> ProPurchaseOutcome
    /// Subscriptions that run now on this Apple account.
    func entitlements() async -> [ProTransaction]
    func unfinished() async -> [ProTransaction]
    /// Everything that happens outside a purchase in the app: renewals, approvals, offer codes,
    /// other devices and refunds.
    func updates() -> AsyncStream<ProTransaction>
    /// Purchases started on the App Store page.
    func purchaseIntents() -> AsyncStream<ProPeriod>
    func finish(_ transaction: ProTransaction) async
    /// Asks the App Store again; can show a sign-in, so only when the user taps Restore. False when they cancel that.
    func sync() async throws -> Bool
}

@MainActor
final class AppStoreProStore: ProStoring {
    private var known: [String: Product] = [:]

    func products() async throws -> [ProProduct] {
        let found = try await Product.products(for: ProPeriod.allCases.map(\.productId))
        for product in found { known[product.id] = product }
        return ProPeriod.allCases.compactMap { period in
            found.first { $0.id == period.productId }.map { ProProduct(period: period, price: $0.price, displayPrice: $0.displayPrice) }
        }
    }

    func purchase(_ product: ProProduct, accountToken: UUID) async throws -> ProPurchaseOutcome {
        if known[product.id] == nil { _ = try await products() }
        guard let item = known[product.id] else { throw StoreKitError.notAvailableInStorefront }
        switch try await item.purchase(options: [.appAccountToken(accountToken)]) {
        case let .success(result): return Self.pro(result).map(ProPurchaseOutcome.purchased) ?? .unverified
        case .pending: return .waitingForApproval
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    func entitlements() async -> [ProTransaction] { await Self.all(Transaction.currentEntitlements) }
    func unfinished() async -> [ProTransaction] { await Self.all(Transaction.unfinished) }

    func updates() -> AsyncStream<ProTransaction> {
        AsyncStream { continuation in
            let task = Task {
                for await result in Transaction.updates { if let value = Self.pro(result) { continuation.yield(value) } }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func purchaseIntents() -> AsyncStream<ProPeriod> {
        AsyncStream { continuation in
            guard #available(iOS 16.4, *) else { return continuation.finish() }
            let task = Task {
                for await intent in PurchaseIntent.intents { if let period = ProPeriod(productId: intent.product.id) { continuation.yield(period) } }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func finish(_ transaction: ProTransaction) async {
        for await result in Transaction.unfinished where result.unsafePayloadValue.id == transaction.id {
            await result.unsafePayloadValue.finish()
        }
    }

    func sync() async throws -> Bool {
        do { try await AppStore.sync(); return true }
        catch StoreKitError.userCancelled { return false }
    }

    private static func all(_ results: Transaction.Transactions) async -> [ProTransaction] {
        var found: [ProTransaction] = []
        for await result in results { if let value = pro(result) { found.append(value) } }
        return found
    }

    /// nil for another product or a signature that is not from Apple.
    private static func pro(_ result: VerificationResult<Transaction>) -> ProTransaction? {
        guard case let .verified(value) = result, ProPeriod(productId: value.productID) != nil else { return nil }
        return ProTransaction(
            id: value.id, originalId: value.originalID, productId: value.productID, accountToken: value.appAccountToken,
            signed: result.jwsRepresentation,
            isRunning: value.revocationDate == nil && !value.isUpgraded && (value.expirationDate ?? .distantFuture) > .now
        )
    }
}
