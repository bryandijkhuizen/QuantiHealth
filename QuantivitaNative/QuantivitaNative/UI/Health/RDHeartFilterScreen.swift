import SwiftUI

/// Filter heart data (docs/design/heart/screens/HeartFilter.dc.html, screen 46) — a sheet,
/// same presentation pattern as RDMergeCenterScreen/RDEditWorkoutScreen elsewhere in the app.
/// Edits a local draft and only writes it to `HeartFilterStore` on "Show N readings", so
/// dismissing without confirming (swipe-to-dismiss) discards whatever was being tried.
///
/// Deliberately not implemented here (see the Heart details report): a live "N readings"
/// count against real HealthKit data (computing it exactly would mean loading the raw
/// samples for whatever period is selected just to preview a number before confirming,
/// which defeats this sheet's own point of staying cheap) and "Save filter" as a named,
/// reusable preset — the three built-in presets below are static, not user-defined.
struct RDHeartFilterScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = HeartFilterStore.shared.filter
    @State private var period = HeartFilterStore.shared.period

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    presetsRow
                    sectionLabel("Period")
                    periodChips
                    sectionLabel("Situation")
                    wrapChips(HeartContext.allCases.map { ctx in
                        (ctx.label, draft.situations.contains(ctx), { toggle(ctx) })
                    })
                    sectionLabel("Time of day")
                    timeGrid
                    sectionLabel("Days")
                    wrapChips(dayOptions)
                    sectionLabel("Heart rate between")
                    bpmRangeControl
                    sectionLabel("Sources")
                    Toggle(isOn: $draft.excludeWorkoutsFromAverages) {
                        Text("Leave workouts out of averages").font(RDFont.bodyBold())
                    }
                    .tint(RDColor.health)
                    .padding(.horizontal, RDSpacing.lg)
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
                .padding(.bottom, 90)
            }
            .background(RDColor.background)
            .navigationTitle("Filter heart data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") { draft = .default; period = .day }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { save() }.font(RDFont.bodyBold())
                }
            }
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title.uppercased()).font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
    }

    private var presetsRow: some View {
        HStack(spacing: 6) {
            presetButton("Morning resting") {
                draft.situations = [.resting]; draft.timesOfDay = [.morning]
            }
            presetButton("Training days") { draft.days = .trainingDays }
            presetButton("Nights only") { draft.situations = [.asleep]; draft.timesOfDay = [.night] }
        }
    }

    private func presetButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(RDFont.captionBold())
                .padding(.horizontal, 12).frame(height: 32)
                .foregroundStyle(RDColor.ink)
                .overlay(Capsule().strokeBorder(RDColor.inactiveBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        }
        .buttonStyle(.plain)
    }

    private var periodChips: some View {
        HStack(spacing: 3) {
            ForEach([HeartPeriod.day, .week, .month, .sixMonth, .year], id: \.self) { p in
                Button { period = p } label: {
                    Text(p.rawValue)
                        .font(RDFont.bodyBold())
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .foregroundStyle(RDColor.ink)
                        .background(period == p ? RDColor.surface : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .shadow(color: .black.opacity(period == p ? 0.12 : 0), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RDColor.background)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
    }

    private func toggle(_ ctx: HeartContext) {
        if draft.situations.contains(ctx) { draft.situations.remove(ctx) } else { draft.situations.insert(ctx) }
    }

    private func toggleTime(_ t: TimeOfDay) {
        if draft.timesOfDay.contains(t) { draft.timesOfDay.remove(t) } else { draft.timesOfDay.insert(t) }
    }

    private var timeGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(TimeOfDay.allCases, id: \.self) { t in
                let on = draft.timesOfDay.contains(t)
                Button { toggleTime(t) } label: {
                    VStack(spacing: 2) {
                        Text(t.label).font(RDFont.bodyBold())
                        Text("\(String(format: "%02d", t.hourRange.lowerBound))–\(String(format: "%02d", t.hourRange.upperBound))").font(RDFont.caption()).opacity(0.8)
                    }
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .foregroundStyle(on ? .white : RDColor.ink)
                    .background(on ? RDColor.ink : RDColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var dayOptions: [(String, Bool, () -> Void)] {
        let options: [(DayFilter, String)] = [(.all, "All days"), (.weekdays, "Weekdays"), (.weekend, "Weekend"), (.trainingDays, "Training days"), (.restDays, "Rest days")]
        return options.map { (filter, label) in (label, draft.days == filter, { draft.days = filter }) }
    }

    private func wrapChips(_ items: [(String, Bool, () -> Void)]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(items.indices, id: \.self) { i in
                let (label, on, action) = items[i]
                Button(action: action) {
                    Text(label)
                        .font(RDFont.bodyBold())
                        .padding(.horizontal, 14).frame(height: 36)
                        .foregroundStyle(on ? .white : RDColor.ink)
                        .background(on ? RDColor.ink : RDColor.surface)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var bpmRangeControl: some View {
        VStack(spacing: 6) {
            HStack {
                stepper(value: draft.minBpm, decrement: { draft.minBpm = max(30, min(draft.minBpm - 5, draft.maxBpm - 10)) }, increment: { draft.minBpm = max(30, min(draft.minBpm + 5, draft.maxBpm - 10)) })
                Text("and").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                stepper(value: draft.maxBpm, decrement: { draft.maxBpm = min(220, max(draft.maxBpm - 5, draft.minBpm + 10)) }, increment: { draft.maxBpm = min(220, max(draft.maxBpm + 5, draft.minBpm + 10)) })
            }
            .padding(.horizontal, RDSpacing.md).padding(.vertical, RDSpacing.sm)
            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(RDColor.background)
                    let lo = CGFloat((draft.minBpm - 30) / 190)
                    let hi = CGFloat((draft.maxBpm - 30) / 190)
                    Capsule().fill(RDColor.health)
                        .frame(width: geo.size.width * max(0, hi - lo))
                        .offset(x: geo.size.width * lo)
                }
            }
            .frame(height: 8)
        }
    }

    private func stepper(value: Double, decrement: @escaping () -> Void, increment: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button(action: decrement) { Text("−").font(.system(size: 18, weight: .bold)).frame(width: 36, height: 36).background(RDColor.background, in: Circle()) }
                .buttonStyle(.plain)
            Text("\(Int(value))").font(.system(size: 18, weight: .heavy)).frame(minWidth: 40)
            Button(action: increment) { Text("+").font(.system(size: 18, weight: .bold)).frame(width: 36, height: 36).background(RDColor.background, in: Circle()) }
                .buttonStyle(.plain)
        }
    }

    private func save() {
        HeartFilterStore.shared.filter = draft
        HeartFilterStore.shared.period = period
        dismiss()
    }
}

/// Minimal flow layout (wraps chips onto multiple lines) — `HStack` would clip or compress
/// chips instead of wrapping, and there's no reason to pull in a layout package for this.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX, y: CGFloat = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
