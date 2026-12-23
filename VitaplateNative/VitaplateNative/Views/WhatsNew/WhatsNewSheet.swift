import SwiftUI

/// One-time "What's New" sheet shown after an app update.
struct WhatsNewSheet: View {
    let release: WhatsNewRelease
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: VPSpacing.xl) {
                    VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                        Text(String(localized: "What’s new in Vitaplate"))
                            .vpText(.screenTitle)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(String(localized: "Version \(release.version)"))
                            .vpText(.small, color: VPColor.inkMuted)
                    }
                    .padding(.top, VPSpacing.xxl)

                    ForEach(release.items) { item in
                        HStack(alignment: .top, spacing: VPSpacing.m) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(VPColor.honeyText)
                                .frame(width: VPSize.touchMin, height: VPSize.touchMin)
                                .background(VPColor.surfaceRaised, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                                Text(item.title).vpText(.bodyStrong)
                                Text(item.detail)
                                    .vpText(.small, color: VPColor.inkMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, VPSpacing.xl)
                .padding(.bottom, VPSpacing.xl)
            }
            VPLine()
            Button(String(localized: "OK"), action: onDone)
                .buttonStyle(.vpPrimary)
                .padding(.horizontal, VPSize.screenMargin)
                .padding(.top, VPSpacing.s)
                .padding(.bottom, VPSpacing.xs)
                .accessibilityIdentifier("whatsNewDone")
        }
        .background(VPColor.ground.ignoresSafeArea())
    }
}

/// Presents `WhatsNewSheet` once per version when `isEligible` becomes true
/// (the tabs are on screen, not Welcome).
struct WhatsNewPresenter: ViewModifier {
    let isEligible: Bool
    let isReturningUser: Bool
    @State private var release: WhatsNewRelease?

    func body(content: Content) -> some View {
        content
            .task(id: isEligible) {
                // Let the tabs settle first: a sheet requested while the root
                // swaps screens is dropped by SwiftUI.
                guard isEligible else { return }
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard !Task.isCancelled else { return }
                evaluate()
            }
            .sheet(isPresented: Binding(
                get: { release != nil },
                set: { if !$0 { dismiss() } }
            )) {
                if let release {
                    WhatsNewSheet(release: release, onDone: dismiss)
                }
            }
    }

    private func evaluate() {
        guard isEligible, release == nil else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-whatsNewPreview") {
            release = WhatsNewCatalog.releases.first
            return
        }
        #endif
        release = WhatsNewStore().pendingRelease(isReturningUser: isReturningUser)
    }

    private func dismiss() {
        WhatsNewStore().markSeen()
        release = nil
    }
}

extension View {
    func whatsNewSheet(isEligible: Bool, isReturningUser: Bool) -> some View {
        modifier(WhatsNewPresenter(isEligible: isEligible, isReturningUser: isReturningUser))
    }
}
