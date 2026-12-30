import Foundation
import os

/// Gets a banner, in this order: is this someone without Pro, may we ask Google for ads, then the ad.
/// `isAllowed` is asked again after every wait, so nothing goes to Google once Pro is there.
@MainActor
final class AdModel: ObservableObject {
    /// Show the button to change the answer to the consent message.
    @Published private(set) var canChangeConsent = false
    @Published var notice: String?

    private static let log = Logger(subsystem: "com.bryandijkh.progressa", category: "ads")
    private let service: any AdServing
    private var source = AdSource.unknown
    private var hasUpdated = false
    private var hasAsked = false
    private var hasStarted = false
    private var work: Task<Void, Never>?

    init(service: (any AdServing)? = nil) { self.service = service ?? GoogleAdService() }

    /// nil when there is no ad to show, for whatever reason.
    func banner(for placement: AdPlacement, width: CGFloat, isAllowed: @escaping () -> Bool) async -> AdBanner? {
        guard isAllowed() else { return nil }
        if source == .unknown { source = await service.source() }
        guard isAllowed(), let unitId = placement.unitId(for: source) else { return nil }
        await settleConsent(asking: true, isAllowed: isAllowed)
        // After a failed update this is the answer of last time, as Google prescribes.
        guard isAllowed(), service.canRequestAds else { return nil }
        if !hasStarted { hasStarted = true; service.start() }
        return await attempt("load \(placement.rawValue)") { try await service.loadBanner(unitId: unitId, width: width) }
    }

    /// Finds out whether the settings need the button, without showing the consent message.
    func checkConsent(isAllowed: @escaping () -> Bool) async { await settleConsent(asking: false, isAllowed: isAllowed) }

    func changeConsent() async {
        do { try await service.changeConsent() }
        catch { notice = "Your ad choices could not be opened. Check your connection and try again." }
        canChangeConsent = service.canChangeConsent
    }

    /// One at a time: two screens must not both show the message. What failed is tried again next time.
    private func settleConsent(asking: Bool, isAllowed: @escaping () -> Bool) async {
        let previous = work
        let task = Task {
            await previous?.value
            if !hasUpdated, isAllowed() { hasUpdated = await attempt("update consent") { try await service.updateConsent() } != nil }
            if asking, hasUpdated, !hasAsked, isAllowed() { hasAsked = await attempt("ask consent") { try await service.askConsentIfRequired() } != nil }
            if hasUpdated { canChangeConsent = service.canChangeConsent }
        }
        work = task
        await task.value
    }

    /// nil when it failed: an ad is never worth an error on the screen.
    private func attempt<T>(_ step: String, _ action: () async throws -> T) async -> T? {
        do { return try await action() }
        catch { Self.log.info("\(step, privacy: .public): \(String(describing: error), privacy: .public)"); return nil }
    }
}

/// The banner of one screen. Empty until an ad has loaded, so there is never a gap.
@MainActor
final class AdSlot: ObservableObject {
    let placement: AdPlacement
    @Published private(set) var banner: AdBanner?
    var isOnScreen = false
    private var isLoading = false

    init(_ placement: AdPlacement) { self.placement = placement }

    func load(from ads: AdModel, width: CGFloat, isAllowed: @escaping () -> Bool) async {
        guard isAllowed() else { banner = nil; return }
        guard banner == nil, !isLoading else { return }
        isLoading = true; defer { isLoading = false }
        let found = await ads.banner(for: placement, width: width) { [weak self] in self?.isOnScreen == true && isAllowed() }
        banner = isAllowed() ? found : nil
    }
}
