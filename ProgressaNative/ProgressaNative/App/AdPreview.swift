#if DEBUG
import SwiftUI

/// `--ads-placeholder`: a grey block with the size of a banner, without Google. For looking at the screens
/// on a network that blocks ads.
@MainActor
final class AdPreview: AdServing {
    static var service: (any AdServing)? { ProcessInfo.processInfo.arguments.contains("--ads-placeholder") ? AdPreview() : nil }

    let canRequestAds = true, canChangeConsent = true
    func source() async -> AdSource { .test }
    func updateConsent() async throws {}
    func askConsentIfRequired() async throws {}
    func changeConsent() async throws {}
    func start() {}

    func loadBanner(unitId: String, width: CGFloat) async throws -> AdBanner {
        let label = UILabel()
        label.text = "Placeholder \(Int(width)) × 50"
        label.textAlignment = .center
        label.backgroundColor = .systemGray3
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
        label.heightAnchor.constraint(equalToConstant: 50).isActive = true
        return AdBanner(view: label, size: CGSize(width: width, height: 50))
    }
}
#endif
