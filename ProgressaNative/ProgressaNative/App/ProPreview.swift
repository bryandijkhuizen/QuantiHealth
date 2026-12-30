#if DEBUG
import SwiftUI

/// The Pro screen with made-up data and no sign-in, App Store or server:
/// `--pro-preview <free|yearly|ending|manual|waiting|other|offline|noprices|me|mefree|locked>`.
struct ProPreview: View {
    private static let kind = UserDefaults.standard.string(forKey: "-pro-preview") ?? "free"
    static var isActive: Bool { ProcessInfo.processInfo.arguments.contains("--pro-preview") }

    @StateObject private var pro = ProPreview.makeModel(kind)
    @StateObject private var model = ProgressaModel()

    static let session = ProgressaSession(accessToken: "", refreshToken: "", userId: "0b6f3a52-6c1e-4a53-9f0e-2f4f5b1c7a01", expiresAt: .distantFuture)

    static func makeModel(_ kind: String) -> SubscriptionModel {
        let user = session.userId
        let defaults = UserDefaults(suiteName: "progressa.pro-preview")!
        defaults.removePersistentDomain(forName: "progressa.pro-preview")
        let memory = SubscriptionMemory(defaults: defaults)
        if kind == "waiting" { memory.setAskedForApproval(.now, by: user) }
        let pro = SubscriptionModel(store: PreviewStore(kind: kind), service: PreviewSubscriptions(kind: kind), memory: memory)
        pro.session = { _ in session }
        pro.open(userId: user)
        return pro
    }

    var body: some View {
        NavigationStack {
            switch Self.kind {
            case "me", "mefree": List { ProSection(); Section { AdChoicesRow() }.pgRow() }.pgScreen().checksAdChoices().navigationTitle("Me")
            case "locked": AnalysisPage(title: "Strength progress") { ForEach(ProFeature.allCases.filter { $0 != .noAds }) { ProGate(feature: $0) { EmptyView() } } }
            default: ProView()
            }
        }
        .task { await pro.refresh() }
        .environmentObject(pro).environmentObject(model)
    }
}

private struct PreviewSubscriptions: SubscriptionServing {
    let kind: String

    func subscription(session: ProgressaSession) async throws -> ProgressaSubscription {
        let end = Calendar.current.date(byAdding: .month, value: 5, to: .now)
        switch kind {
        case "offline": throw URLError(.notConnectedToInternet)
        case "yearly", "me": return .init(isPro: true, tier: "pro", provider: "apple", billingPeriod: "yearly", currentPeriodEnd: end, willRenew: true)
        case "ending": return .init(isPro: true, tier: "pro", provider: "apple", billingPeriod: "monthly", currentPeriodEnd: end, willRenew: false)
        case "manual": return .init(isPro: true, tier: "pro", provider: "manual", currentPeriodEnd: end, willRenew: false)
        default: return .init(isPro: false, tier: "free", willRenew: false)
        }
    }
    func present(signedTransaction: String, session: ProgressaSession) async throws -> ProgressaSubscription { try await subscription(session: session) }
}

@MainActor
private final class PreviewStore: ProStoring {
    let kind: String
    init(kind: String) { self.kind = kind }

    func products() async throws -> [ProProduct] {
        if kind == "noprices" { throw URLError(.notConnectedToInternet) }
        return [ProProduct(period: .yearly, price: 69.99, displayPrice: "€ 69,99"), ProProduct(period: .monthly, price: 6.99, displayPrice: "€ 6,99")]
    }
    func purchase(_ product: ProProduct, accountToken: UUID) async throws -> ProPurchaseOutcome { .waitingForApproval }
    func entitlements() async -> [ProTransaction] {
        kind == "other" ? [ProTransaction(id: 1, originalId: 1, productId: ProPeriod.yearly.productId, accountToken: UUID(), signed: "")] : []
    }
    func unfinished() async -> [ProTransaction] { [] }
    func updates() -> AsyncStream<ProTransaction> { AsyncStream { $0.finish() } }
    func purchaseIntents() -> AsyncStream<ProPeriod> { AsyncStream { $0.finish() } }
    func finish(_ transaction: ProTransaction) async {}
    func sync() async throws -> Bool { true }
}
#endif
