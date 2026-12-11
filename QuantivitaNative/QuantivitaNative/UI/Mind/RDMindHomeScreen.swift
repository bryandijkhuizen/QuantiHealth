import SwiftUI
import HealthKit

/// Mind overview (docs/design/mind/screens/MindHome.dc.html, screen 38) — the week card,
/// streak, quick-start tiles, and the deduplicated "All mindful moments" list. Pushed
/// routes (Setup/Session/Summary) share RDHealthTabs' own NavigationStack via RDMindRoute,
/// the same way RDHealthRoute already works for workout detail.
struct RDMindHomeScreen: View {
    @Binding var mode: RDMode
    @ObservedObject private var controller = MindSessionController.shared
    @State private var moments: [MindMoment] = []
    @State private var weeklyStats = MindWeeklyStats(totalMinutesThisWeek: 0, streakDays: 0, minutesPerDay: [:])
    @State private var filter: MindMomentFilter = .all
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var observerQuery: HKObserverQueryToken?

    private var dailyGoalMinutes: Int { MindSettingsStore.shared.dailyGoalMinutes }

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                if controller.isActive {
                    resumeSessionCard
                }
                weekCard
                quickStartGrid
                momentsHeader
                filterChips
                momentsList
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 110)
        }
        .background(RDColor.background)
        .refreshable { await loadMoments() }
        .task { await loadMoments() }
        .onAppear {
            // Mirrors RDTrainingTabs.onAppear's session.resumeIfNeeded(): a session left
            // running when the app was last killed still needs a resume card here.
            controller.resumeIfNeeded()
            startObserving()
        }
        .onDisappear { stopObserving() }
    }

    // MARK: - Week card

    private var weekCard: some View {
        RDCard {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mindful minutes this week").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(Int(weeklyStats.totalMinutesThisWeek))").font(.system(size: 30, weight: .heavy))
                        Text("min").font(RDFont.bodyBold()).foregroundStyle(RDColor.muted)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Streak").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    Text("\(weeklyStats.streakDays) days").font(RDFont.headline()).foregroundStyle(RDColor.mind)
                }
            }
            weekBars
            Text("Dashed line: your daily goal of \(dailyGoalMinutes) min")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    private var weekBars: some View {
        let days = MindStatsCalculator.weekDays(containing: Date())
        let maxMinutes = max(Double(dailyGoalMinutes) * 1.4, weeklyStats.minutesPerDay.values.max() ?? 0, 1)
        let goalFraction = min(1, Double(dailyGoalMinutes) / maxMinutes)
        let barAreaHeight: CGFloat = 84
        let calendar = Calendar.current

        return ZStack(alignment: .bottom) {
            Rectangle()
                .fill(RDColor.dashedBorder)
                .frame(height: 1)
                .padding(.bottom, barAreaHeight * goalFraction)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(days, id: \.self) { day in
                    let minutes = weeklyStats.minutesPerDay[day] ?? 0
                    let isToday = calendar.isDateInToday(day)
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(minutes > 0 ? RDColor.mind : RDColor.weekDotInactive)
                            .frame(height: max(4, barAreaHeight * min(1, minutes / maxMinutes)))
                        Text(weekdayLetter(for: day))
                            .font(.system(size: 11, weight: isToday ? .bold : .regular))
                            .foregroundStyle(isToday ? RDColor.ink : RDColor.muted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(height: barAreaHeight + 18, alignment: .bottom)
    }

    private func weekdayLetter(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        return String(formatter.shortWeekdaySymbols[Calendar.current.component(.weekday, from: date) - 1].prefix(1))
    }

    // MARK: - Quick start

    private var quickStartGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(MindSessionType.allCases) { type in
                quickStartTile(type)
            }
        }
    }

    private func quickStartTile(_ type: MindSessionType) -> some View {
        Group {
            if type == .calmDown {
                NavigationLink(value: RDMindRoute.session(MindSessionConfig(
                    type: .calmDown, duration: .threeMin, sound: .silence, intervalBell: .off, recordWithWatch: true
                ))) { quickStartTileLabel(type) }
            } else {
                NavigationLink(value: RDMindRoute.setup(type)) { quickStartTileLabel(type) }
            }
        }
        .buttonStyle(.plain)
    }

    private func quickStartTileLabel(_ type: MindSessionType) -> some View {
        RDCard(padding: RDSpacing.md) {
            Image(systemName: type.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(RDColor.mind)
                .frame(width: 36, height: 36)
                .background(RDColor.mindTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(type.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Text(type.hint).font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    // MARK: - Resume

    private var resumeSessionCard: some View {
        NavigationLink(value: RDMindRoute.session(controller.config)) {
            RDCard {
                HStack(spacing: RDSpacing.md) {
                    Image(systemName: controller.config.type.systemImage).foregroundStyle(RDColor.mind)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Session in progress").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                        Text("\(controller.config.type.title) · started \(controller.startedAt.formatted(date: .omitted, time: .shortened))")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(RDColor.muted)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - All mindful moments

    private var momentsHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("All mindful moments").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Spacer()
            Text("From Quantivita and Apple Health").font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
        .padding(.top, RDSpacing.xs)
    }

    private var filterChips: some View {
        HStack(spacing: 6) {
            ForEach(MindMomentFilter.allCases, id: \.self) { candidate in
                RDFilterChip(title: candidate.rawValue, selected: filter == candidate) { filter = candidate }
            }
        }
    }

    private var momentsList: some View {
        let filtered = moments.filter { filter.matches($0) }
        let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.date) }
        let orderedDays = grouped.keys.sorted(by: >)

        return Group {
            if isLoading && moments.isEmpty {
                RDCard { ProgressView().frame(maxWidth: .infinity) }
            } else if filtered.isEmpty {
                RDCard { Text("No mindful moments yet.").font(RDFont.caption()).foregroundStyle(RDColor.muted) }
            } else {
                RDListCard {
                    ForEach(orderedDays, id: \.self) { day in
                        Text(dayGroupLabel(day).uppercased())
                            .font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                            .padding(.horizontal, RDSpacing.lg).padding(.top, RDSpacing.md).padding(.bottom, 2)
                        ForEach(grouped[day] ?? []) { moment in
                            momentRow(moment)
                            if moment.id != (grouped[day] ?? []).last?.id { RDRowDivider().padding(.leading, RDSpacing.lg) }
                        }
                    }
                }
            }
            if let errorText {
                RDUnavailableNotice(text: errorText)
            }
        }
    }

    private func dayGroupLabel(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    private func momentRow(_ moment: MindMoment) -> some View {
        HStack(spacing: RDSpacing.md) {
            Circle()
                .fill(moment.isSession ? RDColor.mind : RDColor.mcp)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(momentTitle(moment)).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                Text(momentSubtitle(moment)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            Spacer()
        }
        .frame(minHeight: 60)
        .padding(.horizontal, RDSpacing.lg)
    }

    private func momentTitle(_ moment: MindMoment) -> String {
        switch moment.kind {
        case .session(let minutes):
            // HealthKit's mindfulSession metadata carries no public "Breathe vs Reflect"
            // distinction for Apple's own app, so every non-Quantivita source is shown as a
            // plain "Session" rather than guessing which Apple Mindfulness feature it was.
            return "Session · \(Int(minutes.rounded())) min"
        case .stateOfMind(let valence, _):
            return MindCheckIn.scaleLabels[Self.scalePosition(forValence: valence)]
        }
    }

    private func momentSubtitle(_ moment: MindMoment) -> String {
        let time = moment.date.formatted(date: .omitted, time: .shortened)
        switch moment.kind {
        case .session:
            if let start = moment.quantivitaHeartRateStart, let end = moment.quantivitaHeartRateEnd {
                return "\(time) · \(moment.sourceLabel) · heart rate \(Int(start)) → \(Int(end))"
            }
            return "\(time) · \(moment.sourceLabel)"
        case .stateOfMind(_, let labels):
            return "\(time) · State of mind" + (labels.isEmpty ? "" : " · \(labels.joined(separator: ", "))")
        }
    }

    private static func scalePosition(forValence valence: Double) -> Int {
        let count = MindCheckIn.scaleLabels.count
        let position = Int(((valence + 1) / 2 * Double(count - 1)).rounded())
        return max(0, min(count - 1, position))
    }

    // MARK: - Data

    private func loadMoments() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await MindKitService.shared.fetchMoments(daysBack: 30)
            moments = fetched
            weeklyStats = MindStatsCalculator.weeklyStats(moments: fetched)
            errorText = nil
        } catch {
            errorText = "Couldn't load Apple Health data. \(error.localizedDescription)"
        }
    }

    private func startObserving() {
        guard observerQuery == nil else { return }
        let query = MindKitService.shared.observeMindfulSessionChanges { Task { await loadMoments() } }
        observerQuery = HKObserverQueryToken(query: query)
    }

    private func stopObserving() {
        guard let observerQuery else { return }
        MindKitService.shared.stopObserving(observerQuery.query)
        self.observerQuery = nil
    }
}

/// HKObserverQuery isn't Equatable/Hashable in a way @State needs to compare cleanly across
/// view updates — wrapping it sidesteps that without pulling HealthKit types into @State machinery.
private struct HKObserverQueryToken {
    let query: HKObserverQuery
}
