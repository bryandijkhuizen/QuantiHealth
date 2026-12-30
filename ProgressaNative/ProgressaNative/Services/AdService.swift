import GoogleMobileAds
import StoreKit
import UIKit
import UserMessagingPlatform

/// A banner that has loaded, with the size it needs now.
@MainActor
final class AdBanner: ObservableObject {
    let view: UIView
    @Published var size: CGSize
    /// Google's banner does not keep its delegate alive.
    fileprivate var delegate: AnyObject?

    init(view: UIView, size: CGSize) { self.view = view; self.size = size }
}

/// Everything the app asks of Google. Nothing goes to Google before one of these is called.
@MainActor
protocol AdServing: AnyObject {
    func source() async -> AdSource
    /// Asks Google whether this person has to be asked for consent.
    func updateConsent() async throws
    /// Shows the consent message when it is needed and not answered yet.
    func askConsentIfRequired() async throws
    var canRequestAds: Bool { get }
    /// The rules where this person is ask for a way to change the answer.
    var canChangeConsent: Bool { get }
    func changeConsent() async throws
    func start()
    func loadBanner(unitId: String, width: CGFloat) async throws -> AdBanner
}

/// Google Mobile Ads and Google's consent messages. It gets no data about the user: no account, no
/// health or workout data, no location and no keywords.
@MainActor
final class GoogleAdService: AdServing {
    /// Apple signs where the app was installed from: `production` is the App Store. TestFlight and App
    /// Review are `sandbox`. Debug builds and the simulator never get as far as asking.
    func source() async -> AdSource {
        #if DEBUG || targetEnvironment(simulator)
        return .test
        #else
        guard case let .verified(app)? = try? await AppTransaction.shared else { return .unknown }
        return app.environment == .production ? .live : .test
        #endif
    }

    // MARK: Consent

    func updateConsent() async throws {
        let parameters = RequestParameters()
        #if DEBUG
        // Pretends to be in the EU, from anywhere: `--ads-eea`. `--ads-reset` forgets the answer.
        if ProcessInfo.processInfo.arguments.contains("--ads-reset") { ConsentInformation.shared.reset() }
        if ProcessInfo.processInfo.arguments.contains("--ads-eea") {
            let debug = DebugSettings()
            debug.geography = .EEA
            parameters.debugSettings = debug
        }
        #endif
        try await ConsentInformation.shared.requestConsentInfoUpdate(with: parameters)
    }

    func askConsentIfRequired() async throws { try await ConsentForm.loadAndPresentIfRequired(from: nil) }
    var canRequestAds: Bool { ConsentInformation.shared.canRequestAds }
    var canChangeConsent: Bool { ConsentInformation.shared.privacyOptionsRequirementStatus == .required }
    func changeConsent() async throws { try await ConsentForm.presentPrivacyOptionsForm(from: nil) }

    // MARK: Ads

    func start() {
        let configuration = MobileAds.shared.requestConfiguration
        // Never personalized, whatever the answer to the consent message is.
        configuration.publisherPrivacyPersonalizationState = .disabled
        configuration.setPublisherFirstPartyIDEnabled(false)
        configuration.coarseLocationCollectionEnabled = false
        // The app is rated 12+.
        configuration.maxAdContentRating = .parentalGuidance
        MobileAds.shared.disableSDKCrashReporting()
        MobileAds.shared.start()
    }

    func loadBanner(unitId: String, width: CGFloat) async throws -> AdBanner {
        let view = BannerView(adSize: inlineAdaptiveBanner(width: width, maxHeight: 60))
        view.adUnitID = unitId
        let banner = AdBanner(view: view, size: .zero)
        let delegate = BannerDelegate(banner)
        banner.delegate = delegate
        view.delegate = delegate
        try await withCheckedThrowingContinuation { continuation in
            delegate.loaded = continuation
            view.load(Request())
        }
        return banner
    }
}

@MainActor
private final class BannerDelegate: NSObject, BannerViewDelegate {
    var loaded: CheckedContinuation<Void, Error>?
    private weak var banner: AdBanner?

    init(_ banner: AdBanner) { self.banner = banner }

    // Also called when Google replaces the ad later on; a failure then leaves the old one in place.
    func bannerViewDidReceiveAd(_ bannerView: BannerView) {
        banner?.size = bannerView.adSize.size
        loaded?.resume(); loaded = nil
    }

    func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
        loaded?.resume(throwing: error); loaded = nil
    }
}
