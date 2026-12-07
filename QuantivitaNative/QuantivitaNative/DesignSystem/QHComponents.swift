import SwiftUI

/// Reusable SwiftUI components built on the QH design tokens (QHTheme.swift), matching
/// the visual language of the Quantivita Desktop web dashboard.

/// Neutral card surface replacing ad-hoc frosted/glass panels.
struct QHCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content.qhCard() }
}

/// Consistent section title, optionally paired with a domain-colored icon.
struct QHSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    var domain: QHDomain? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: QHSpacing.sm) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(domain?.color ?? .secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.qhSectionTitle)
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// A short trend readout, e.g. "+3%" with a directional arrow. Kept visually neutral —
/// direction here is informational, not a value judgement (not every metric's "up" is good).
struct QHTrend {
    enum Direction { case up, down, flat }
    let direction: Direction
    let text: String
}

struct QHTrendIndicator: View {
    let trend: QHTrend
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.caption2.weight(.bold))
            Text(trend.text).font(.caption2.weight(.semibold))
        }
        .foregroundStyle(.secondary)
    }
    private var symbol: String {
        switch trend.direction {
        case .up: "arrow.up.right"
        case .down: "arrow.down.right"
        case .flat: "arrow.right"
        }
    }
}

/// Minimal line sparkline with a subtle flat-color fill — no gradients.
struct QHSparkline: View {
    let values: [Double]
    var color: Color = .secondary

    var body: some View {
        GeometryReader { geo in
            if values.count > 1, let low = values.min(), let high = values.max() {
                let span = max(high - low, 0.0001)
                let stepX = geo.size.width / CGFloat(values.count - 1)
                let points: [CGPoint] = values.enumerated().map { index, value in
                    let x = CGFloat(index) * stepX
                    let normalized = (value - low) / span
                    let y = geo.size.height * (1 - CGFloat(normalized))
                    return CGPoint(x: x, y: y)
                }
                ZStack {
                    Path { path in
                        guard let first = points.first else { return }
                        path.move(to: CGPoint(x: first.x, y: geo.size.height))
                        path.addLines(points)
                        path.addLine(to: CGPoint(x: points.last?.x ?? 0, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(color.opacity(0.12))
                    Path { path in
                        guard let first = points.first else { return }
                        path.move(to: first)
                        path.addLines(points)
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

/// Wraps chart content with a consistent title and card surface.
struct QHChartContainer<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var domain: QHDomain? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: QHSpacing.md) {
            QHSectionHeader(title: title, subtitle: subtitle, domain: domain)
            content
        }
        .qhCard()
    }
}

/// Metric card: domain icon → label → large tabular value → unit → optional trend/sparkline/secondary info.
struct QHMetricCard: View {
    let domain: QHDomain
    var icon: String? = nil
    let label: String
    let value: String
    var unit: String? = nil
    var trend: QHTrend? = nil
    var sparkline: [Double]? = nil
    var secondary: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: QHSpacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: icon ?? domain.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(domain.color)
                Text(label)
                    .font(.qhLabel)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let trend { QHTrendIndicator(trend: trend) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.qhValue(26))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            if let sparkline, sparkline.count > 1 {
                QHSparkline(values: sparkline, color: domain.color)
                    .frame(height: 28)
            }
            if let secondary {
                Text(secondary).font(.caption).foregroundStyle(.secondary)
            }
        }
        .qhCard()
    }
}

/// One metric shown in a workout card's key-stats row.
struct QHWorkoutMetric: Identifiable {
    let id = UUID()
    let label: String
    let value: String
}

/// Workout card: date/time/device line → bold title → key metrics row → muted metadata.
struct QHWorkoutCard: View {
    let title: String
    let dateText: String
    var deviceText: String? = nil
    var metrics: [QHWorkoutMetric] = []
    var badge: String? = nil
    var badgeColor: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: QHSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text([dateText, deviceText].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(badgeColor)
                }
            }
            Text(title)
                .font(.headline)
                .lineLimit(2)
            if !metrics.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: QHSpacing.lg) {
                    ForEach(metrics) { metric in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(metric.value)
                                .font(.qhValue(17))
                                .foregroundStyle(.primary)
                            Text(metric.label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .qhCard()
    }
}

/// Consistent segmented period/range selector.
struct QHPeriodSelector<Option: Hashable & CaseIterable & RawRepresentable>: View
where Option.RawValue == String, Option.AllCases: RandomAccessCollection {
    @Binding var selection: Option

    var body: some View {
        Picker("Range", selection: $selection) {
            ForEach(Option.allCases, id: \.self) { option in
                Text(option.rawValue).tag(option)
            }
        }
        .pickerStyle(.segmented)
    }
}

/// Grid of equal-width columns at the standard spacing, for laying out metric cards.
struct QHStatGrid<Content: View>: View {
    var columns: Int = 2
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: QHSpacing.md), count: columns),
            spacing: QHSpacing.md
        ) {
            content
        }
    }
}

/// Standard empty state: icon, title, optional supporting message.
struct QHEmptyState: View {
    let systemImage: String
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: QHSpacing.sm) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(QHSpacing.xl)
        .frame(maxWidth: .infinity)
    }
}

/// Standard inline loading state.
struct QHLoadingState: View {
    var label: String? = nil

    var body: some View {
        HStack(spacing: QHSpacing.sm) {
            ProgressView()
            if let label {
                Text(label).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(QHSpacing.lg)
    }
}

/// A full-width primary action button at the redesign's standard size (52pt tall, 14pt
/// radius). Color carries meaning here — see QHAccent: orange is always Strava upload,
/// indigo is always Merge/primary.
struct QHBigButton: View {
    let title: String
    var systemImage: String? = nil
    var background: Color = QHAccent.primary
    var foreground: Color = .white
    var isLoading: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView().tint(foreground)
                } else {
                    if let systemImage { Image(systemName: systemImage).font(.system(size: 17, weight: .semibold)) }
                    Text(title).font(.system(size: 17, weight: .bold))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
        }
        .foregroundStyle(foreground)
        .background(background, in: RoundedRectangle(cornerRadius: QHRadius.control, style: .continuous))
        .disabled(isLoading)
    }
}

/// Pins its content to the bottom in the redesign's sticky-bar chrome: translucent white,
/// a hairline on top, safe-area padding below.
struct QHStickyBar<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: QHSpacing.sm) { content }
            .padding(.horizontal, QHSpacing.lg)
            .padding(.top, QHSpacing.md)
            .padding(.bottom, QHSpacing.sm)
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    Rectangle().fill(QHSurface.border).frame(height: 1)
                    Color(uiColor: .systemBackground).opacity(0.97)
                }
            }
            .background(.bar)
    }
}

/// One line in a workout card's status row: a colored dot/check and a label, e.g.
/// "Not on Strava" (orange) or "On Strava" (success green). Matches the redesign's
/// fixed color rule — pass `.strava`/`.success`/`.progressa`/`.health` via `color`.
struct QHStatusLabel: View {
    enum Style { case dot, check }
    let text: String
    var color: Color = .secondary
    var style: Style = .dot

    var body: some View {
        HStack(spacing: 6) {
            switch style {
            case .dot:
                Circle().fill(color).frame(width: 8, height: 8)
            case .check:
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
            }
            Text(text)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(color)
    }
}

/// A small action button used inline in a status row, e.g. "Upload" or "Merge".
struct QHInlineActionButton: View {
    let title: String
    var background: Color
    var foreground: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 36)
        }
        .foregroundStyle(foreground)
        .background(background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Persistent Health/Training switcher (see docs/progressa-integration.md §2.4). A small,
/// always-visible pill rather than a buried Settings toggle, so switching feels like
/// switching worlds rather than changing a preference.
struct QHEnvironmentSwitcher: View {
    @Binding var environment: AppEnvironment

    var body: some View {
        HStack(spacing: 2) {
            segment(.health, label: "Health", domain: .heart)
            segment(.training, label: "Training", domain: .training)
        }
        .padding(3)
        .background(QHSurface.card, in: Capsule())
        .overlay { Capsule().strokeBorder(QHSurface.border, lineWidth: 1) }
    }

    private func segment(_ value: AppEnvironment, label: String, domain: QHDomain) -> some View {
        let isSelected = environment == value
        return Button {
            withAnimation(QHAnimation.standard) { environment = value }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: domain.icon)
                Text(label)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isSelected ? Color.white : .secondary)
            .padding(.horizontal, QHSpacing.md)
            .padding(.vertical, QHSpacing.xs)
            .background(isSelected ? domain.color : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
