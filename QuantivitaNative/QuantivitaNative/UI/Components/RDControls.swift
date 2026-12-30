import SwiftUI

/// Generic pill segmented control (System / Light / Dark in You).
struct RDSegmentedControl<T: Hashable>: View {
    let options: [(value: T, title: String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.value) { option in
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(RDFont.bodyBold())
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .foregroundStyle(selection == option.value ? RDColor.ink : RDColor.muted)
                        .background(selection == option.value ? RDColor.surfaceRaised : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RDColor.background)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous).strokeBorder(RDColor.line, lineWidth: 1))
    }
}

/// Pill filter chip (Mind's list of moments).
struct RDFilterChip: View {
    let title: String
    let selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(RDFont.captionBold())
                .padding(.horizontal, 14)
                .frame(height: 34)
                .foregroundStyle(selected ? RDColor.background : RDColor.ink)
                .background(selected ? RDColor.ink : RDColor.surface)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The current tab's title, pinned above every top-level tab's content via
/// `.safeAreaInset(edge: .top, spacing: 0)` — never inside scrollable content, so it can't
/// scroll out of view.
struct RDAppHeader: View {
    let title: String
    var showDivider = false

    var body: some View {
        Text(title).font(RDFont.sized(22, .bold)).foregroundStyle(RDColor.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.sm)
            .background(RDColor.hudPanel).background(.ultraThinMaterial)
            .overlay(alignment: .bottom) {
                Divider().opacity(showDivider ? 1 : 0)
            }
    }
}

/// Reports how far a ScrollView's content has scrolled, so an ancestor (the tabs container)
/// can show the sticky header's bottom hairline only once the user has actually scrolled —
/// pair with `.coordinateSpace(name: "rdScroll")` on the enclosing ScrollView.
struct RDScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

extension View {
    func rdReportScrollOffset() -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: RDScrollOffsetKey.self, value: geo.frame(in: .named("rdScroll")).minY)
        })
    }
}
