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
                            .font(.largeTitle.bold())
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Version \(release.version)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 36)

                    ForEach(release.items) { item in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: item.symbol)
                                .font(.title2)
                                .foregroundStyle(.tint)
                                .frame(width: 36)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline)
                                Text(item.detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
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
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .accessibilityIdentifier("whatsNewDone")
        }
        .presentationBackground(RDColor.background)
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
