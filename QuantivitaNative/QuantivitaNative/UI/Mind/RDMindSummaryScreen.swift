import SwiftUI

/// Summary + check-in (docs/design/mind/screens/MindSummary.dc.html, screen 41). HRV is
/// only ever shown when MindKitService actually found real samples bracketing the session —
/// Quantivita doesn't measure HRV itself (§5).
struct RDMindSummaryScreen: View {
    let session: MindSession
    @Binding var path: NavigationPath
    @State private var vitals: MindSummaryVitals?
    @State private var scalePosition = 3
    @State private var selectedTags: Set<String> = []
    @State private var isSaving = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                savedBanner
                Text("\(session.type.title) · \(Int(session.durationMinutes.rounded())) min")
                    .font(RDFont.sized(30, .heavy))
                    .foregroundStyle(RDColor.ink)
                Text(timeRangeText)
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)

                VStack(spacing: RDSpacing.md) {
                    vitalsCard
                    checkInCard
                }
                .padding(.top, RDSpacing.md)
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.top, RDSpacing.xl)
            .padding(.bottom, 140)
        }
        .background(RDColor.background)
        .safeAreaInset(edge: .bottom) { actionButtons }
        .navigationBarBackButtonHidden()
        .task { await loadVitals() }
    }

    private var savedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark").font(RDFont.sized(13, .black))
            Text("SAVED TO APPLE HEALTH").font(RDFont.sized(13, .bold)).tracking(0.4)
        }
        .foregroundStyle(session.savedToHealth ? RDColor.mind : RDColor.muted)
    }

    private var timeRangeText: String {
        "Today \(session.startedAt.formatted(date: .omitted, time: .shortened)) – \(session.endedAt.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: - Vitals

    /// This session's own time window, used by the HRV tile/heart-rate chart to deep-link
    /// into `RDHeartHourScreen` (screen 44) anchored on this session's samples.
    private var sessionHourRoute: RDHealthRoute {
        .heart(.hour(DateInterval(start: session.startedAt, duration: max(session.endedAt.timeIntervalSince(session.startedAt), 60))))
    }

    private var vitalsCard: some View {
        RDCard {
            // RDStatGrid takes a fixed [RDStatTile] array, so it can't host a NavigationLink
            // in just the HRV cell; the grid is inlined here so only that tile can link to Heart.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RDSpacing.lg), count: hrvRowVisible ? 3 : (session.type == .calmDown ? 2 : 1)), alignment: .leading, spacing: RDSpacing.lg) {
                if let start = session.heartRateStartBpm, let end = session.heartRateEndBpm {
                    RDStatTile(value: "\(Int(start))→\(Int(end))", label: "Heart rate")
                }
                if hrvRowVisible, let before = vitals?.hrvBeforeMs, let after = vitals?.hrvAfterMs {
                    NavigationLink(value: RDHealthRoute.heart(.trend(metric: .hrv, period: .week, selected: nil))) {
                        RDStatTile(value: "\(Int(before))→\(Int(after))", label: "HRV", valueSuffix: "ms")
                    }
                    .buttonStyle(.plain)
                }
                if let breaths = session.guidedBreathCount {
                    RDStatTile(value: "\(breaths)", label: "Breaths")
                }
            }
            if let series = vitals?.heartRateSeries, series.count > 1 {
                NavigationLink(value: sessionHourRoute) {
                    MindHeartRateChart(series: series).frame(height: 60)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var hrvRowVisible: Bool { vitals?.hrvBeforeMs != nil && vitals?.hrvAfterMs != nil }

    // MARK: - Check-in

    private var checkInCard: some View {
        RDCard {
            Text("How do you feel now?").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            scaleRow
            HStack {
                Text("Very unpleasant").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                Spacer()
                Text("Very pleasant").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            Text(MindCheckIn.scaleLabels[scalePosition])
                .font(RDFont.bodyBold()).foregroundStyle(RDColor.mind)
                .frame(maxWidth: .infinity, alignment: .center)
            tagsRow
            Text("Saved as State of Mind in Apple Health.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    private var scaleRow: some View {
        HStack(spacing: 6) {
            ForEach(0..<MindCheckIn.scaleLabels.count, id: \.self) { index in
                let size: CGFloat = [38, 34, 31, 28, 31, 34, 38][index]
                Button { scalePosition = index } label: {
                    Circle()
                        .fill(scaleDotColor(index))
                        .frame(width: size, height: size)
                        .overlay(
                            Circle().strokeBorder(Color.white, lineWidth: scalePosition == index ? 3 : 0)
                        )
                        .overlay(
                            Circle().strokeBorder(RDColor.mind, lineWidth: scalePosition == index ? 2 : 0)
                                .padding(-2)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(MindCheckIn.scaleLabels[index])
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func scaleDotColor(_ index: Int) -> Color {
        if index == scalePosition { return RDColor.mind }
        return index < 3 ? RDColor.progressaTint : (index == 3 ? RDColor.weekDotInactive : RDColor.mindTint)
    }

    private var tagsRow: some View {
        FlowLayoutHStack {
            ForEach(MindCheckIn.availableTags, id: \.self) { tag in
                let selected = selectedTags.contains(tag)
                Button {
                    if selected { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                } label: {
                    Text(tag)
                        .font(RDFont.captionBold())
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .foregroundStyle(selected ? RDColor.onPrimary : RDColor.ink)
                        .background(selected ? RDColor.primary : RDColor.surface)
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(selected ? .clear : RDColor.inactiveBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Actions

    private var actionButtons: some View {
        VStack(spacing: 6) {
            Button {
                Task { await saveCheckIn() }
            } label: {
                if isSaving {
                    ProgressView().tint(RDColor.onPrimary).frame(maxWidth: .infinity).frame(height: RDMetrics.primaryButtonHeight)
                } else {
                    Text("Save check-in")
                        .font(RDFont.headline()).foregroundStyle(RDColor.onPrimary)
                        .frame(maxWidth: .infinity).frame(height: RDMetrics.primaryButtonHeight)
                }
            }
            .background(RDColor.primary)
            .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
            .disabled(isSaving)

            Button("Skip") { path = NavigationPath() }
                .font(RDFont.bodyBold())
                .foregroundStyle(RDColor.primaryText)
                .frame(height: 40)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
        .padding(.bottom, RDSpacing.md)
        .background(RDColor.hudPanel).background(.ultraThinMaterial)
    }

    private func saveCheckIn() async {
        isSaving = true
        defer { isSaving = false }
        let savedToHealth = await MindKitService.shared.saveCheckIn(
            MindCheckIn(scalePosition: scalePosition, labels: Array(selectedTags), createdAt: Date(), savedToHealth: false),
            at: session.endedAt
        )
        var checkIn = MindCheckIn(scalePosition: scalePosition, labels: Array(selectedTags), createdAt: Date(), savedToHealth: savedToHealth)
        if !savedToHealth {
            MindSettingsStore.shared.saveLocalCheckIn(checkIn, forExternalId: session.externalId)
        }
        var updatedSession = session
        updatedSession.checkIn = checkIn
        MindSettingsStore.shared.recordSession(updatedSession)
        path = NavigationPath()
    }

    private func loadVitals() async {
        async let series = MindKitService.shared.fetchHeartRateSeries(from: session.startedAt, to: session.endedAt)
        async let hrv = MindKitService.shared.fetchHRVBeforeAfter(sessionStart: session.startedAt, sessionEnd: session.endedAt)
        let seriesValue = try? await series
        let hrvValue = try? await hrv
        vitals = MindSummaryVitals(
            heartRateStartBpm: session.heartRateStartBpm, heartRateEndBpm: session.heartRateEndBpm,
            heartRateSeries: seriesValue ?? [], hrvBeforeMs: hrvValue?.before, hrvAfterMs: hrvValue?.after
        )
    }
}

/// Small line chart (screen 41's heart-rate sparkline) — a plain SwiftUI Path, no charting
/// dependency needed for one sparkline.
private struct MindHeartRateChart: View {
    let series: [Double]

    var body: some View {
        GeometryReader { geo in
            let minValue = series.min() ?? 0
            let maxValue = max(series.max() ?? 1, minValue + 1)
            Path { path in
                for (index, value) in series.enumerated() {
                    let x = geo.size.width * CGFloat(index) / CGFloat(series.count - 1)
                    let fraction = (value - minValue) / (maxValue - minValue)
                    let y = geo.size.height * (1 - fraction)
                    if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(RDColor.mind, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }
}

/// Simple wrapping row for the mood tags — HStack alone would clip/scroll past the card's
/// width instead of wrapping to a second line like the mockup.
private struct FlowLayoutHStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0, totalHeight: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth + size.width > width, rowWidth > 0 {
                totalHeight += rowHeight + 6
                rowWidth = 0; rowHeight = 0
            }
            rowWidth += size.width + 6
            rowHeight = max(rowHeight, size.height)
        }
        totalHeight += rowHeight
        return CGSize(width: width, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += rowHeight + 6; rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + 6
            rowHeight = max(rowHeight, size.height)
        }
    }
}
