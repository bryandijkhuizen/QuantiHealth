import Foundation

/// Whether the signed-in user has Progressa Pro. The server decides. When it cannot be reached, a
/// running purchase of this user on this phone counts, and otherwise what the server said last.
@MainActor
final class SubscriptionModel: ObservableObject {
    enum Access: Equatable { case checking, free, pro }
    enum LoadState: Equatable { case idle, loading, loaded, failed(String) }

    @Published private(set) var access: Access = .checking
    /// What the server said last, now or on an earlier day.
    @Published private(set) var subscription: ProgressaSubscription?
    /// The last question to the server got an answer.
    @Published private(set) var isConfirmed = false
    /// This Apple account pays for the Pro of another Progressa account.
    @Published private(set) var isUsedByOtherAccount = false
    @Published private(set) var isWaitingForApproval = false
    @Published private(set) var products: [ProProduct] = []
    @Published private(set) var productState: LoadState = .idle
    @Published private(set) var isBusy = false
    /// The outcome of buying or restoring, to show once.
    @Published var notice: String?
    /// Someone tapped a subscription on the App Store page.
    @Published var askedFor: ProPeriod?

    /// A usable sign-in; `true` asks for a new token after the server refused the current one.
    var session: (Bool) async -> ProgressaSession? = { _ in nil }

    private(set) var userId: String?
    private let store: any ProStoring
    private let service: any SubscriptionServing
    private let memory: SubscriptionMemory
    private let now: () -> Date
    private var listeners: [Task<Void, Never>] = []
    private var work: Task<Void, Never>?
    /// Purchases the server said no to; asked again after Restore or a new start of the app.
    private var refused: Set<UInt64> = []
    private var refusal: PurchaseRefusal?

    init(store: (any ProStoring)? = nil, service: any SubscriptionServing = SubscriptionService(),
         memory: SubscriptionMemory = SubscriptionMemory(), now: @escaping () -> Date = { .now }) {
        self.store = store ?? AppStoreProStore()
        self.service = service
        self.memory = memory
        self.now = now
    }

    deinit { listeners.forEach { $0.cancel() } }

    var isPro: Bool { access == .pro }
    /// The server said so. Someone we could not check may have Pro, and sees no ads.
    var isKnownFree: Bool { access == .free && isConfirmed }
    /// Apple can change or stop this subscription.
    var canManage: Bool { isPro && (subscription?.isPro != true || subscription?.isFromApple == true) }

    // MARK: Following along

    /// Listens for purchases as long as the app runs. Called once, at the start of the app.
    func start() {
        guard listeners.isEmpty else { return }
        let updates = store.updates(), intents = store.purchaseIntents()
        listeners = [
            Task { [weak self] in for await transaction in updates { await self?.refresh(including: [transaction]) } },
            Task { [weak self] in for await period in intents { self?.askedFor = period } },
        ]
        if userId != nil { Task { await refresh() } }
    }

    /// Called on every change of user: nobody gets the Pro of the previous one.
    func open(userId next: String?) {
        guard next != userId else { return }
        userId = next
        subscription = nil; isConfirmed = false; isUsedByOtherAccount = false; isWaitingForApproval = false
        refused = []; notice = nil; access = .checking
        guard let next else { return }
        if let last = memory.last(for: next) {
            subscription = last.subscription
            if last.isStillPro(at: now()) { access = .pro }
        }
        isWaitingForApproval = memory.isWaitingForApproval(next, now: now())
        if !listeners.isEmpty { Task { await refresh() } }
    }

    /// The account is gone.
    func forget() { if let userId { memory.forget(userId) } }

    /// Sends purchases the server has not confirmed yet and asks what the user has. One at a time,
    /// and it goes on when the screen that asked for it closes.
    func refresh() async { await refresh(including: []) }

    private func refresh(including fresh: [ProTransaction]) async {
        let previous = work
        let task = Task { await previous?.value; await self.settle(fresh) }
        work = task
        await task.value
    }

    private func settle(_ fresh: [ProTransaction]) async {
        guard let userId else { return } // a purchase stays unfinished until its owner signs in
        func adding(_ extra: [ProTransaction], to list: [ProTransaction]) -> [ProTransaction] {
            list + extra.filter { item in !list.contains { $0.id == item.id } }
        }
        let running = adding(fresh.filter(\.isRunning), to: await store.entitlements())
        let open = adding(fresh, to: await store.unfinished()).filter { canBelong($0, to: userId) }
        var isUnsettled = false
        var asked: Set<UInt64> = []
        refusal = nil

        for transaction in open {
            asked.insert(transaction.id)
            if case .later = await present(transaction, userId: userId) { isUnsettled = true; break }
        }
        var answer = try? await withSession(userId) { try await self.service.subscription(session: $0) }
        if let current = answer, !(current.isPro && current.isFromApple) {
            // Bought before the server kept track, or on another device.
            for transaction in running where canBelong(transaction, to: userId) && !asked.contains(transaction.id) && !refused.contains(transaction.id) {
                switch await present(transaction, userId: userId) {
                case let .answered(value): answer = value
                case .refused: break
                case .later: isUnsettled = true
                }
            }
        }

        guard self.userId == userId else { return }
        if open.contains(where: \.isRunning) { setWaiting(false, userId) }
        else { isWaitingForApproval = memory.isWaitingForApproval(userId, now: now()) }
        isConfirmed = answer != nil && (!isUnsettled || answer?.isPro == true)
        if let answer {
            subscription = answer
            memory.save(StoredSubscription(subscription: answer, checkedAt: now()), for: userId)
        }
        isUsedByOtherAccount = running.contains { !counts($0, for: userId) && !isExpiredRefusal($0) }
        let known = isConfirmed ? answer?.isPro == true : memory.last(for: userId)?.isStillPro(at: now()) == true
        access = known || (!isConfirmed && running.contains { counts($0, for: userId) }) ? .pro : .free
    }

    private enum Answer { case answered(ProgressaSubscription), refused, later }

    private func present(_ transaction: ProTransaction, userId: String) async -> Answer {
        do {
            let value = try await withSession(userId) { try await self.service.present(signedTransaction: transaction.signed, session: $0) }
            memory.setOwner(userId, of: transaction.originalId)
            await store.finish(transaction)
            return .answered(value)
        } catch let error as PurchaseRefusal {
            if error.isOtherUser { memory.setOwner(SubscriptionMemory.someoneElse, of: transaction.originalId) }
            refused.insert(transaction.id)
            refusal = error
            await store.finish(transaction)
            return .refused
        } catch { return .later }
    }

    /// Never offer the server a purchase that names another user: it would be refused, finished and lost.
    private func canBelong(_ transaction: ProTransaction, to userId: String) -> Bool {
        transaction.accountToken == nil || transaction.accountToken == UUID(uuidString: userId)
    }

    private func counts(_ transaction: ProTransaction, for userId: String) -> Bool {
        guard canBelong(transaction, to: userId), !refused.contains(transaction.id) else { return false }
        guard transaction.accountToken == nil, let owner = memory.owner(of: transaction.originalId) else { return true }
        return owner == userId
    }

    /// Refused for another reason than belonging to someone else.
    private func isExpiredRefusal(_ transaction: ProTransaction) -> Bool {
        guard let userId, canBelong(transaction, to: userId), refused.contains(transaction.id) else { return false }
        return memory.owner(of: transaction.originalId) != SubscriptionMemory.someoneElse
    }

    private func withSession<T>(_ userId: String, _ request: (ProgressaSession) async throws -> T) async throws -> T {
        guard let current = await session(false), current.userId == userId else { throw URLError(.userAuthenticationRequired) }
        do { return try await request(current) }
        catch ProgressaClientError.server(401, _) {
            guard let renewed = await session(true), renewed.userId == userId else { throw URLError(.userAuthenticationRequired) }
            return try await request(renewed)
        }
    }

    // MARK: Buying

    func loadProducts() async {
        guard productState != .loading else { return }
        productState = .loading
        do {
            let found = try await store.products()
            if !found.isEmpty { products = found }
            productState = products.isEmpty ? .failed("The App Store does not offer Progressa Pro right now. Try again later.") : .loaded
        } catch {
            productState = products.isEmpty ? .failed("The prices could not be loaded from the App Store. Check your connection and try again.") : .loaded
        }
    }

    func purchase(_ product: ProProduct) async {
        guard !isBusy, let userId else { return }
        guard let token = UUID(uuidString: userId) else { notice = "Sign in again before you subscribe."; return }
        isBusy = true; defer { isBusy = false }
        do {
            switch try await store.purchase(product, accountToken: token) {
            case let .purchased(transaction):
                await refresh(including: [transaction])
                guard self.userId == userId else { return }
                if let refusal { notice = refusal.message }
                else if isPro { notice = isConfirmed ? nil : "Your purchase went through and you can use Pro now. Your account is updated as soon as our server can be reached." }
                else if isUsedByOtherAccount { notice = Self.otherAccount }
                else { notice = "Your purchase went through, but Pro is not active yet. Tap Restore purchases in a few minutes." }
            case .waitingForApproval: if self.userId == userId { setWaiting(true, userId) }
            case .unverified: notice = "The App Store could not confirm this purchase. Tap Restore purchases to try again."
            case .cancelled: break
            }
        } catch { notice = "The purchase did not go through. \(error.localizedDescription)" }
    }

    func restore() async {
        guard !isBusy, let userId else { return }
        isBusy = true; defer { isBusy = false }
        do { guard try await store.sync() else { return } }
        catch { notice = "The App Store could not be reached. Try again later."; return }
        refused = []
        await refresh()
        guard self.userId == userId else { return }
        if isPro { notice = "Progressa Pro is active on your account." }
        else if isUsedByOtherAccount { notice = Self.otherAccount }
        else if let refusal { notice = refusal.message }
        else if !isConfirmed { notice = "Our server could not be reached. Try again later." }
        else { notice = "This Apple account has no running Progressa Pro subscription." }
    }

    static let otherAccount = "The subscription on this Apple account belongs to another Progressa account. Sign in with that account to use Pro."

    private func setWaiting(_ waiting: Bool, _ userId: String) {
        memory.setAskedForApproval(waiting ? now() : nil, by: userId)
        isWaitingForApproval = waiting
    }
}
