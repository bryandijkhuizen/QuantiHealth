import SwiftUI

/// Main (Health > Log): Strava summary, split-run banner, this week's workout cards.
/// Mockup uses a custom in-content header; this uses the native large-title nav bar instead,
/// so Detail/SyncCenter get real push navigation for free — a chrome choice, not a data one.
struct RDWorkoutLogScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var uploadTarget: Workout?
    @State private var mergeCandidate: SplitRunCandidate?

    private var splitRunCandidates: [SplitRunCandidate] { SplitRunCandidate.detect(in: model.displayWorkouts) }
    private var hiddenIds: Set<String> { Set(splitRunCandidates.flatMap { [$0.first.id, $0.second.id] }) }
    private var toUploadCount: Int { model.stravaQueue.filter(\.canUpload).count }
    private var firstUploadWorkout: Workout? {
        guard let item = model.stravaQueue.first(where: \.canUpload) else { return nil }
        return model.displayWorkouts.first { $0.id == item.id }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                HStack {
                    Spacer()
                    NavigationLink(value: RDHealthRoute.syncCenter) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(RDColor.primary)
                    }
                }
                .padding(.top, RDSpacing.xs)
                stravaSummaryCard
                if let candidate = splitRunCandidates.first { splitRunBanner(candidate) }
                RDSectionHeader(title: "This week").padding(.top, RDSpacing.xs)
                ForEach(rows) { row in rowView(row) }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 110)
            .rdReportScrollOffset()
        }
        .coordinateSpace(name: "rdScroll")
        .background(RDColor.background)
        .sheet(item: $uploadTarget) { workout in RDUploadScreen(workout: workout) }
        .sheet(item: $mergeCandidate) { candidate in RDMergeScreen(first: candidate.first, second: candidate.second) }
        .task { await model.refreshStravaQueue() }
    }

    private var stravaIconBackground: Color {
        toUploadCount > 0 ? RDColor.stravaTint : (splitRunCandidates.isEmpty ? RDColor.stravaTint : RDColor.primaryTint)
    }
    private var stravaIconForeground: Color {
        toUploadCount > 0 ? RDColor.strava : (splitRunCandidates.isEmpty ? RDColor.strava : RDColor.primary)
    }
    private var stravaIconSystemImage: String {
        toUploadCount > 0 ? "arrow.up" : (splitRunCandidates.isEmpty ? "checkmark" : "arrow.triangle.merge")
    }

    private var stravaSummaryCard: some View {
        RDCard {
            HStack(spacing: RDSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(stravaIconBackground)
                    Image(systemName: stravaIconSystemImage).font(.system(size: 17, weight: .bold)).foregroundStyle(stravaIconForeground)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Strava").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(stravaSummarySubtitle).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
            }
            HStack(spacing: RDSpacing.sm) {
                if let target = firstUploadWorkout {
                    RDButton(title: "Upload to Strava", style: .strava, size: .medium) {
                        uploadTarget = target
                    }
                } else {
                    RDButton(title: "Nothing to upload", style: .neutral, size: .medium) {}
                        .disabled(true)
                }
                NavigationLink(value: RDHealthRoute.syncCenter) {
                    Text("Sync center")
                        .font(RDFont.bodyBold())
                        .foregroundStyle(RDColor.ink)
                        .frame(height: RDMetrics.secondaryButtonHeight)
                        .padding(.horizontal, 16)
                        .background(RDColor.background)
                        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                }
            }
        }
    }

    private var stravaSummarySubtitle: String {
        var parts: [String] = []
        if toUploadCount > 0 { parts.append("\(toUploadCount) ready to upload") }
        if !splitRunCandidates.isEmpty { parts.append("\(splitRunCandidates.count) split run\(splitRunCandidates.count == 1 ? "" : "s") to merge") }
        return parts.isEmpty ? "All synced" : parts.joined(separator: " · ")
    }

    private func splitRunBanner(_ candidate: SplitRunCandidate) -> some View {
        RDCard(background: RDColor.primaryTint) {
            HStack(alignment: .top, spacing: RDSpacing.md) {
                Image(systemName: "arrow.triangle.merge").font(.system(size: 19)).foregroundStyle(RDColor.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your run was split in two").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("Two runs on \(candidate.first.startTime.formatted(.dateTime.day().month(.abbreviated))), only \(candidate.gapMinutes) min apart. Stick them together into one activity.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.primaryTintText)
                }
            }
            RDButton(title: "Merge activities", style: .primary, size: .medium) { mergeCandidate = candidate }
        }
    }

    private enum Row: Identifiable {
        case workout(Workout)
        case splitRun(SplitRunCandidate)
        var id: String {
            switch self {
            case .workout(let workout): return workout.id
            case .splitRun(let candidate): return "split-\(candidate.id)"
            }
        }
        var sortDate: Date {
            switch self {
            case .workout(let workout): return workout.startTime
            case .splitRun(let candidate): return candidate.first.startTime
            }
        }
    }

    private var rows: [Row] {
        let hidden = hiddenIds
        let ordinary = model.displayWorkouts.filter { !hidden.contains($0.id) }.map(Row.workout)
        let merged = ordinary + splitRunCandidates.map(Row.splitRun)
        return merged.sorted { $0.sortDate > $1.sortDate }
    }

    @ViewBuilder private func rowView(_ row: Row) -> some View {
        switch row {
        case .workout(let workout):
            NavigationLink(value: RDHealthRoute.workoutDetail(workout)) { workoutCard(workout) }
                .buttonStyle(.plain)
        case .splitRun(let candidate):
            splitRunRow(candidate)
        }
    }

    private func workoutCard(_ workout: Workout) -> some View {
        RDCard {
            VStack(alignment: .leading, spacing: RDSpacing.sm) {
                HStack {
                    Text(dateLabel(workout)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Spacer()
                    if workout.progressaDetails != nil {
                        Text("PROGRESSA")
                            .font(RDFont.micro()).tracking(0.3)
                            .foregroundStyle(RDColor.progressa)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RDColor.progressaTint)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                Text(workout.progressaWorkoutTitle ?? workout.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                RDStatRow(tiles: statTiles(workout))
            }
            RDRowDivider()
            statusFooter(workout)
        }
    }

    private func statTiles(_ workout: Workout) -> [RDStatTile] {
        if let details = workout.progressaDetails {
            return [
                RDStatTile(value: "\(Int(workout.effectiveDurationMinutes)) min", label: "Time"),
                RDStatTile(value: "\(details.exerciseCount) · \(details.totalSets)", label: "Exercises · sets"),
                RDStatTile(value: "\(Int(workout.effectiveEnergyKcal))", label: "kcal"),
            ]
        }
        if workout.distanceMeters > 0 {
            let km = workout.distanceMeters / 1000
            return [
                RDStatTile(value: km.formatted(.number.precision(.fractionLength(1))), label: "Distance", valueSuffix: "km"),
                RDStatTile(value: "\(Int(workout.durationMinutes)) min", label: "Time"),
                RDStatTile(value: "\(Int(workout.energyKcal))", label: "kcal"),
            ]
        }
        return [
            RDStatTile(value: "\(Int(workout.durationMinutes)) min", label: "Time"),
            RDStatTile(value: "\(Int(workout.energyKcal))", label: "kcal"),
        ]
    }

    private func dateLabel(_ workout: Workout) -> String {
        let day = Calendar.current.isDateInToday(workout.startTime) ? "Today" : workout.startTime.formatted(.dateTime.day().month(.abbreviated))
        let time = workout.startTime.formatted(date: .omitted, time: .shortened)
        let source = workout.sourceName ?? (workout.source == "strava" ? "Strava" : "Apple Watch")
        return "\(day) \(time) · \(source)"
    }

    private func statusFooter(_ workout: Workout) -> some View {
        let item = model.stravaQueue.first { $0.id == workout.id }
        let (text, tone): (String, RDInlineStatusChip.Tone) = {
            switch item?.state {
            case "ready", "existing": return ("On Strava", .success)
            case "failed": return ("Upload failed", .strava)
            case "processing", "uncertain": return ("Checking Strava…", .neutral)
            case "blocked": return (item?.error ?? "Needs review", .neutral)
            default: return ("Not on Strava", .strava)
            }
        }()
        let actionable = item == nil || item?.canUpload == true || item?.canCheck == true
        let actionTitle = item?.canCheck == true ? "Check" : (item?.state == "failed" ? "Retry" : "Upload")
        return RDWorkoutStatusFooter(
            chips: [RDInlineStatusChip(text: text, tone: tone)],
            actionTitle: actionable ? actionTitle : nil,
            actionStyle: .strava,
            action: actionable ? { uploadTarget = workout } : nil
        )
    }

    private func splitRunRow(_ candidate: SplitRunCandidate) -> some View {
        VStack(spacing: 0) {
            NavigationLink(value: RDHealthRoute.workoutDetail(candidate.first)) {
                splitRunPart(candidate.first, label: "part 1")
            }
            .buttonStyle(.plain)
            .background(RDColor.surface)
            .clipShape(.rect(topLeadingRadius: RDRadius.card, topTrailingRadius: RDRadius.card))
            HStack(spacing: RDSpacing.sm) {
                Rectangle().fill(RDColor.primary).frame(width: 2, height: 24)
                    .overlay(alignment: .center) {
                        VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(RDColor.primary).frame(width: 2, height: 2) } }
                    }
                Text("\(candidate.gapMinutes) min gap · watch stopped")
                    .font(RDFont.captionBold()).foregroundStyle(RDColor.primaryTintText)
                Spacer()
                RDButton(title: "Merge", systemImage: "arrow.triangle.merge", style: .primary, size: .small, fillWidth: false) {
                    mergeCandidate = candidate
                }
            }
            .padding(.horizontal, RDSpacing.lg).padding(.vertical, RDSpacing.xs)
            .background(RDColor.background)
            NavigationLink(value: RDHealthRoute.workoutDetail(candidate.second)) {
                splitRunPart(candidate.second, label: "part 2")
            }
            .buttonStyle(.plain)
            .background(RDColor.surface)
            .clipShape(.rect(bottomLeadingRadius: RDRadius.card, bottomTrailingRadius: RDRadius.card))
        }
    }

    private func splitRunPart(_ workout: Workout, label: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(dateLabel(workout)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                Text("\(workoutKindLabel(workout)) · \(label)").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if workout.distanceMeters > 0 {
                    Text((workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(1))) + " km").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                }
                Text("\(Int(workout.durationMinutes)) min").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
        .padding(RDSpacing.lg)
    }

    private func workoutKindLabel(_ workout: Workout) -> String {
        switch workout.typeCode {
        case 1, 2, 8: return "Running"
        case 3: return "Cycling"
        case 4: return "Swimming"
        default: return workout.title
        }
    }
}
