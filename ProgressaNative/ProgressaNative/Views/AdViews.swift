import SwiftUI

/// What is in the card around a banner: that it is an ad, the way to Pro, and the ad.
struct AdCardContent: View {
    @ObservedObject var banner: AdBanner
    @State private var showingPro = false
    @Environment(\.pgAccent) private var accent

    var body: some View {
        VStack(spacing: PGSpacing.md) {
            HStack {
                PGTag("Sponsored")
                Spacer(minLength: 0)
                Button("Remove ads") { showingPro = true }
                    .font(PGFont.captionBold()).foregroundStyle(accent.text)
                    .frame(minHeight: PGMetrics.minTouchTarget)
                    .buttonStyle(.borderless)
            }
            // The touch area of the button is higher than the line it is on.
            .padding(.vertical, -PGSpacing.sm)
            AdBannerView(view: banner.view).frame(width: banner.size.width, height: banner.size.height)
        }
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $showingPro) { ProSheet() }
    }
}

/// The ad as a card on an `AnalysisPage`.
struct AdCard: View {
    @ObservedObject var slot: AdSlot
    var body: some View {
        if let banner = slot.banner { PGCard(padding: AdLayout.padding) { AdCardContent(banner: banner) } }
    }
}

/// The ad as a section of a list.
struct AdSection: View {
    @ObservedObject var slot: AdSlot
    var body: some View {
        if let banner = slot.banner {
            Section {
                AdCardContent(banner: banner)
                    .listRowInsets(EdgeInsets(top: AdLayout.padding, leading: AdLayout.padding, bottom: AdLayout.padding, trailing: AdLayout.padding))
            }
            .pgRow()
        }
    }
}

enum AdLayout {
    static let padding = PGSpacing.md
    /// Between the edge of the screen and the ad: the margin of a list or page, at most 20, and the padding of the card.
    static let margin: CGFloat = 32

    /// Room for the ad on a screen this wide.
    static func width(on screen: CGFloat) -> CGFloat { min(screen - 2 * margin, 468) }
}

private struct AdBannerView: UIViewRepresentable {
    let view: UIView

    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ container: UIView, context: Context) {
        guard view.superview !== container else { return }
        container.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: container.centerXAnchor), view.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
    }
}

extension View {
    /// Loads the ad of this screen for someone without Pro. Never during a workout.
    func loadsAd(_ slot: AdSlot) -> some View { modifier(AdLoading(slot: slot)) }
    /// Finds out whether `AdChoicesRow` is needed.
    func checksAdChoices() -> some View { modifier(AdChoicesCheck()) }
}

private struct AdLoading: ViewModifier {
    let slot: AdSlot
    @EnvironmentObject private var ads: AdModel
    @EnvironmentObject private var pro: SubscriptionModel
    @EnvironmentObject private var model: ProgressaModel
    @State private var width: CGFloat = 0

    private struct Trigger: Equatable { let isAllowed: Bool, hasWidth: Bool }

    func body(content: Content) -> some View {
        content
            .background { GeometryReader { screen in Color.clear.onAppear { width = screen.size.width }.onChange(of: screen.size.width) { width = $0 } } }
            .onAppear { slot.isOnScreen = true }
            .onDisappear { slot.isOnScreen = false }
            .task(id: Trigger(isAllowed: isAllowed, hasWidth: width > 0)) {
                guard width > 0 else { return }
                await slot.load(from: ads, width: AdLayout.width(on: width)) { isAllowed }
            }
    }

    private var isAllowed: Bool { pro.isKnownFree && model.activeWorkout == nil }
}

private struct AdChoicesCheck: ViewModifier {
    @EnvironmentObject private var ads: AdModel
    @EnvironmentObject private var pro: SubscriptionModel

    func body(content: Content) -> some View {
        content
            .task(id: pro.isKnownFree) { if pro.isKnownFree { await ads.checkConsent { pro.isKnownFree } } }
            .alert("Ad choices", isPresented: Binding(get: { ads.notice != nil }, set: { if !$0 { ads.notice = nil } })) {
                Button("OK") { ads.notice = nil }
            } message: { Text(ads.notice ?? "") }
    }
}

/// Changes the answer to the consent message, where the law asks for that. The list needs `checksAdChoices()`.
struct AdChoicesRow: View {
    @EnvironmentObject private var ads: AdModel
    @EnvironmentObject private var pro: SubscriptionModel

    var body: some View {
        if pro.isKnownFree, ads.canChangeConsent {
            Button { Task { await ads.changeConsent() } } label: {
                PGNavRow(title: "Ad choices", subtitle: "Change what you allowed for ads", systemImage: "hand.tap")
            }
        }
    }
}
