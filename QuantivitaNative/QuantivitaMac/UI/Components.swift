import SwiftUI

/// Sport icon in the sport's colour.
struct SportIcon: View {
    var sport: Sport
    var size: CGFloat = 18
    var tinted = true

    var body: some View {
        Image(systemName: sport.symbol)
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(tinted ? sport.color : QV.muted)
            .frame(width: size + 6, height: size + 4)
            .accessibilityHidden(true)
    }
}

/// A row of choices in one rounded box: the period, or a filter.
struct Segmented<Value: Hashable>: View {
    var label: String
    var options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(QVFont.text(14, .medium))
                        .foregroundStyle(on ? QV.ink : QV.muted)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(on ? QV.control : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(QV.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(QV.line))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// The switch "Compare with previous period".
struct CompareSwitch: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let none = state.periodKey == .all
        Button { state.compare.toggle() } label: {
            HStack(spacing: 9) {
                Capsule().fill(state.compareOn ? QV.mintFill : QV.control)
                    .frame(width: 34, height: 20)
                    .overlay(alignment: state.compareOn ? .trailing : .leading) {
                        Circle().fill(state.compareOn ? QV.onMint : QV.muted).frame(width: 14, height: 14).padding(3)
                    }
                Text(none ? "No previous period for All time" : "Compare with previous period")
                    .font(QVFont.text(13)).foregroundStyle(QV.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(none)
        .opacity(none ? 0.75 : 1)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(state.compareOn ? "On" : "Off")
        .animation(.easeOut(duration: 0.15), value: state.compareOn)
    }
}

/// Page title with, on most pages, the period controls. Stays in place while the page scrolls.
struct PageHeader: View {
    @Environment(AppState.self) private var state
    var title: String
    var sport: Sport?
    var controls = true
    /// Off on a page that has nothing to compare with.
    var compare = true

    var body: some View {
        @Bindable var state = state
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) { titleView; Spacer(minLength: 0); controlsView(period: $state.periodKey) }
            VStack(alignment: .leading, spacing: 10) { titleView; controlsView(period: $state.periodKey) }
        }
        .padding(.horizontal, QV.pageMargin).padding(.top, 20).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(QV.bg)
    }

    private var titleView: some View {
        HStack(spacing: 12) {
            if let sport { SportIcon(sport: sport, size: 28) }
            Text(title).font(QVFont.head(40)).tracking(-0.8).foregroundStyle(QV.ink).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private func controlsView(period: Binding<PeriodKey>) -> some View {
        if controls {
            HStack(spacing: 18) {
                if compare { CompareSwitch() }
                Segmented(label: "Period", options: PeriodKey.allCases.map { ($0, $0.label) }, selection: period)
            }
        }
    }
}

/// Card title, with something on the right.
struct CardHeader<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        let heading = Text(title).font(QVFont.head(20)).foregroundStyle(QV.ink).accessibilityAddTraits(.isHeader)
        // A legend that does not fit next to the title goes under it instead of being cut off.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 20) { heading.lineLimit(1); Spacer(minLength: 0); trailing }
            VStack(alignment: .leading, spacing: 8) { heading; trailing }
        }
        .padding(.bottom, 14)
    }
}

extension CardHeader where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// A mint text link.
struct LinkButton: View {
    var title: String
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title).font(QVFont.text(14, .medium)).foregroundStyle(QV.mint).underline(hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A quiet button: "Show all 35".
struct QuietButton: View {
    var title: String
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title).font(QVFont.text(14, .medium)).foregroundStyle(QV.ink)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(hover ? QV.control : QV.raised, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(QV.line))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Marks a calculated value, such as an estimated 1RM or recovery.
struct EstimateTag: View {
    var body: some View {
        Text("Estimate").font(QVFont.text(12, .medium)).foregroundStyle(QV.muted)
            .padding(.horizontal, 5)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(QV.muted, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
    }
}

/// The difference with the previous period: an arrow and a few words. Takes its line even when empty, so nothing jumps.
struct DeltaLabel: View {
    var delta: Delta?
    var suffix = ""

    var body: some View {
        HStack(spacing: 3) {
            if let delta {
                if let direction = delta.direction {
                    Image(systemName: direction == .up ? "arrow.up" : direction == .down ? "arrow.down" : "minus")
                        .font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
                }
                Text(delta.text + (delta.direction == nil || delta.direction == .same ? "" : suffix))
            } else {
                Text(" ")
            }
        }
        .font(QVFont.text(13)).foregroundStyle(QV.muted).lineLimit(1).minimumScaleFactor(0.85)
        .frame(minHeight: 20, alignment: .leading)
    }
}

/// A big number with its unit: "318 km".
struct BigValue: View {
    var value: String
    var unit: String = ""
    var size: CGFloat = 28

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(value).font(QVFont.head(size)).tracking(size > 24 ? -0.3 : 0).foregroundStyle(QV.ink)
            if !unit.isEmpty { Text(unit).font(QVFont.text(size > 24 ? 14 : 13, .medium)).foregroundStyle(QV.muted) }
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Equal columns with a thin line between them.
struct DividedColumns<Item: Identifiable, Cell: View>: View {
    var items: [Item]
    var padding: CGFloat = 20
    @ViewBuilder var cell: (Item) -> Cell

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                cell(item)
                    .padding(.leading, i == 0 ? 0 : padding).padding(.trailing, i == items.count - 1 ? 0 : padding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(QV.line).frame(width: 1) } }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Key figures at the top of a sport page.
struct KPIRow: View {
    struct Item: Identifiable {
        var label: String
        var value: String
        var unit: String = ""
        var delta: Delta?
        var id: String { label }
    }

    var items: [Item]

    var body: some View {
        DividedColumns(items: items) { item in
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label).labelStyle()
                BigValue(value: item.value, unit: item.unit)
                DeltaLabel(delta: item.delta)
            }
        }
        .card()
    }
}

/// Up to three insights next to each other.
struct InsightsCard: View {
    @Environment(AppState.self) private var state
    var insights: [Insight]
    /// On Overview each insight names its sport.
    var showSport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if insights.isEmpty {
                Text("Insights").font(QVFont.head(20)).foregroundStyle(QV.ink).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                Text("Nothing unusual this period.").font(QVFont.text()).foregroundStyle(QV.muted)
            } else {
                CardHeader(title: "Insights")
                DividedColumns(items: insights, padding: 24) { insight in
                    VStack(alignment: .leading, spacing: 7) {
                        if showSport {
                            HStack(spacing: 5) {
                                SportIcon(sport: insight.sport, size: 14)
                                Text(insight.sport.title).font(QVFont.text(13)).foregroundStyle(QV.muted)
                            }
                        }
                        Text(insight.headline).font(QVFont.head(16)).foregroundStyle(QV.ink).fixedSize(horizontal: false, vertical: true)
                        Text(insight.evidence).font(QVFont.text()).foregroundStyle(QV.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        if insight.estimate { EstimateTag() }
                        Spacer(minLength: 0)
                        LinkButton(title: insight.linkLabel) { state.go(.sport(insight.sport), target: insight.target) }
                    }
                }
            }
        }
        .card()
    }
}

/// Small text line under the page title.
struct PageNote: View {
    var text: String

    var body: some View {
        Text(text).font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, -6).padding(.bottom, -8)
    }
}

/// Swatch in a chart legend, drawn with the same pattern as the bars.
struct LegendSwatch: View {
    var color: Color
    var pattern: BarPattern = .solid

    var body: some View {
        Canvas { context, size in
            BarPattern.fill(&context, Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3), color: color, pattern: pattern, partial: false)
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

struct LegendText: View {
    var text: String
    var body: some View { Text(text).font(QVFont.text(13)).foregroundStyle(QV.muted) }
}
