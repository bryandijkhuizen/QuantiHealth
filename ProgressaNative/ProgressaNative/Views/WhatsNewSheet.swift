import SwiftUI

/// One-time "What's New" sheet shown after an app update.
struct WhatsNewSheet: View {
    let appName: String
    let release: WhatsNewRelease
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("What’s new in \(appName)")
                            .font(PGFont.largeTitle()).foregroundStyle(PGColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Version \(release.version)")
                            .font(PGFont.caption())
                            .foregroundStyle(PGColor.muted)
                    }
                    .padding(.top, 36)

                    ForEach(release.items) { item in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.tint)
                                .frame(width: 44, height: 44)
                                .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                                Text(item.detail)
                                    .font(PGFont.caption())
                                    .foregroundStyle(PGColor.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            }

            Button(action: onDone) {
                Text("OK")
            }
            .buttonStyle(.pgPrimary)
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .accessibilityIdentifier("whatsNewDone")
        }
        .background(PGColor.background.ignoresSafeArea())
    }
}

/// Presents `WhatsNewSheet` once per version when `isEligible` becomes true
/// (the signed-in app shell is on screen).
struct WhatsNewPresenter: ViewModifier {
    let appName: String
    let isEligible: Bool
    let isReturningUser: Bool
    @State private var release: WhatsNewRelease?

    func body(content: Content) -> some View {
        content
            .task(id: isEligible) {
                // Let the signed-in shell settle first: a sheet requested while the root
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
                    WhatsNewSheet(appName: appName, release: release, onDone: dismiss)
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
    func whatsNewSheet(appName: String, isEligible: Bool, isReturningUser: Bool) -> some View {
        modifier(WhatsNewPresenter(appName: appName, isEligible: isEligible, isReturningUser: isReturningUser))
    }
}
