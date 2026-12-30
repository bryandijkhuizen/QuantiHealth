import SwiftUI
import UIKit

/// Detail: stats grid, "Where this workout lives", full per-exercise set breakdown (weight ×
/// reps × RIR, BEST/PR badges, volume, estimated 1RM via Epley — docs/design/plans/screens/
/// Detail.dc.html), sticky merge bar. Entirely computed from this workout's own logged
/// sets plus the log's history; adds no new storage. Design deviation: the mock
/// shows a dumbbell exercise's footer as "Weight per dumbbell" instead of an Est. 1RM, and omits
/// its BEST badge — that needs an equipment-type flag the logged data doesn't carry, so every
/// exercise here gets the same volume + Est. 1RM footer and badge logic regardless of equipment.
struct RDWorkoutDetailScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let workout: Workout

    @State private var showAllExercises = false
    @State private var showAllLaps = false
    @State private var showMerge = false
    @State private var showEdit = false

    /// `workout` is the value captured at navigation time; once an edit saves, re-read it
    /// from the model so the stats/sets on screen reflect what was just saved without
    /// needing to pop back to the log first.
    private var liveWorkout: Workout { model.logWorkouts.first { $0.id == workout.id } ?? workout }

    /// This workout's split-run partner, if the log's gap heuristic found one — so the
    /// generic "Merge with previous or next" button starts pre-filled instead of empty.
    private var splitRunPartner: Workout? {
        let candidate = SplitRunCandidate.detect(in: model.displayWorkouts).first { $0.first.id == workout.id || $0.second.id == workout.id }
        return candidate.map { $0.first.id == workout.id ? $0.second : $0.first }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(dateLabel).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Text(liveWorkout.progressaWorkoutTitle ?? liveWorkout.title).font(RDFont.title()).foregroundStyle(RDColor.ink)
                }
                .padding(.top, RDSpacing.xs)

                RDCard { statTileGrid }
                if let laps = model.vitaApps?.laps(for: liveWorkout) { lapsCard(laps) }
                whereThisLivesCard
                exercisesCard
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 140)
        }
        .background(RDColor.background)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    HStack(spacing: 4) { Image(systemName: "chevron.left"); Text("Log") }
                        .font(RDFont.body())
                }
            }
            if liveWorkout.progressaDetails != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { showEdit = true }.font(RDFont.bodyBold())
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            // Merging works on Health activities.
            if !liveWorkout.isProgressa {
                RDBottomActionBar {
                    RDButton(title: "Merge with previous or next activity", systemImage: "arrow.triangle.merge", style: .tint, size: .medium) {
                        showMerge = true
                    }
                }
            }
        }
        .sheet(isPresented: $showMerge) { RDMergeCenterScreen(first: liveWorkout, second: splitRunPartner) }
        .sheet(isPresented: $showEdit) { RDEditWorkoutScreen(workout: liveWorkout) }
        .task { await model.loadVitaApps() }
    }

    /// "x-apple-health://" is the documented URL scheme for opening the Health app directly
    private func openAppleHealth() {
        if let url = URL(string: "x-apple-health://") { UIApplication.shared.open(url) }
    }

    private var dateLabel: String {
        let day = Calendar.current.isDateInToday(liveWorkout.startTime) ? "Today, " + liveWorkout.startTime.formatted(.dateTime.day().month(.wide)) : liveWorkout.startTime.formatted(.dateTime.day().month(.wide))
        let time = liveWorkout.startTime.formatted(date: .omitted, time: .shortened)
        let source = liveWorkout.sourceLabel
        return "\(day) · \(time) · \(source)"
    }

    /// The workout's own time window, used by the heart-rate tiles to deep-link into
    /// `RDHeartHourScreen` (screen 44) anchored exactly on this workout's heart-rate samples.
    private var heartRateHourRoute: RDHealthRoute {
        .heart(.hour(DateInterval(start: liveWorkout.startTime, duration: max(liveWorkout.effectiveDurationMinutes * 60, 60))))
    }

    // RDStatGrid takes a fixed [RDStatTile] array, so it can't host a NavigationLink in just
    // one cell; the grid is inlined here (same 2-column layout) so the heart-rate tiles alone
    // can link to Heart's hour screen.
    private var statTileGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RDSpacing.lg), count: 2), alignment: .leading, spacing: RDSpacing.lg) {
            RDStatTile(value: "\(liveWorkout.shownDurationMinutes()) min", label: "Duration", valueSize: 24)
            RDStatTile(value: "\(Int(liveWorkout.effectiveEnergyKcal))", label: "Energy", valueSuffix: "kcal", valueSize: 24)
            heartRateTile(value: liveWorkout.averageHeartRate, label: "Avg heart rate")
            heartRateTile(value: liveWorkout.maxHeartRate, label: "Max heart rate")
        }
    }

    @ViewBuilder
    private func heartRateTile(value: Double, label: String) -> some View {
        let tile = RDStatTile(value: value > 0 ? "\(Int(value))" : "—", label: label, valueSuffix: "bpm", valueSize: 24)
        if value > 0 {
            NavigationLink(value: heartRateHourRoute) { tile }.buttonStyle(.plain)
        } else {
            tile
        }
    }

    private static let shownLaps = 10

    /// Lap times from Vitaskate, for a session on a 400 m track.
    private func lapsCard(_ laps: SkatingLaps) -> some View {
        RDCard {
            RDSectionHeader(title: "Laps", trailing: "\(laps.laps.count) of 400 m · Vitaskate")
            if let best = laps.bestSeconds {
                RDStatTile(value: lapTime(best), label: "Best lap", valueSuffix: "s", valueSize: 24)
            }
            VStack(spacing: 0) {
                ForEach(showAllLaps ? laps.laps : Array(laps.laps.prefix(Self.shownLaps))) { lap in
                    if lap.number > 1 { RDRowDivider() }
                    lapRow(lap, isBest: lap.number == laps.bestNumber)
                }
            }
            if laps.laps.count > Self.shownLaps, !showAllLaps {
                Button("Show all \(laps.laps.count) laps") { showAllLaps = true }
                    .font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryText)
            }
            if laps.laps.contains(where: { !$0.counts }) {
                Text("A lap with a pause or an unsure start does not count for the best lap.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func lapRow(_ lap: SkatingLaps.Lap, isBest: Bool) -> some View {
        HStack {
            Text("Lap \(lap.number)").font(RDFont.body()).foregroundStyle(RDColor.muted).frame(width: 72, alignment: .leading)
            Text("\(lapTime(lap.seconds)) s").font(isBest ? RDFont.bodyBold() : RDFont.body()).foregroundStyle(lap.counts ? RDColor.ink : RDColor.muted)
            Spacer()
            if isBest {
                Text("BEST")
                    .font(RDFont.sized(11, .bold)).foregroundStyle(RDColor.success)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RDColor.successTint, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else if !lap.counts {
                Text("Not counted").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
        .padding(.vertical, RDSpacing.sm)
        .accessibilityElement(children: .combine)
    }

    private func lapTime(_ seconds: Double) -> String {
        seconds.formatted(.number.precision(.fractionLength(1)))
    }

    private var whereThisLivesCard: some View {
        RDCard {
            RDSectionHeader(title: "Where this workout lives").padding(.horizontal, 0)
            if !liveWorkout.isProgressa {
                RDLinkStatusRow(kind: .health, title: "Apple Health", status: "Source", statusColor: RDColor.success, onTap: openAppleHealth)
            }
            if let details = liveWorkout.progressaDetails {
                RDLinkStatusRow(kind: .progressa, title: "Progressa", status: "\(liveWorkout.isProgressa ? "Source" : "Linked") · \(details.exerciseCount) exercises", statusColor: RDColor.success)
            }
        }
    }

    private var exercisesCard: some View {
        Group {
            if let details = liveWorkout.progressaDetails {
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Exercises").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                        Spacer()
                        Text("\(details.exerciseCount) exercises · \(details.totalSets) sets").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    ForEach(showAllExercises ? details.exercises : Array(details.exercises.prefix(3))) { exercise in
                        exerciseDetailCard(exercise)
                    }
                    if !showAllExercises, details.exercises.count > 3 {
                        Button {
                            showAllExercises = true
                        } label: {
                            Text("Show \(details.exercises.count - 3) more exercise\(details.exercises.count - 3 == 1 ? "" : "s")")
                                .font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryText)
                                .frame(maxWidth: .infinity).frame(height: RDMetrics.secondaryButtonHeight)
                                .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    /// Full set-by-set breakdown for one exercise (weight × reps × RIR), with BEST/PR badges and
    /// a volume + estimated-1RM footer — all computed from this workout's own logged sets plus
    /// the log's history, no new storage. BEST marks this workout's own
    /// highest-Epley-1RM set for the exercise; PR upgrades that badge when it also beats every
    /// other logged workout's best set for the same exercise name.
    private func exerciseDetailCard(_ exercise: ProgressaExercise) -> some View {
        let breakdown = exerciseBreakdown(for: exercise)
        return RDCard {
            Text(exercise.name).font(RDFont.headline()).foregroundStyle(RDColor.ink)
            HStack {
                Text("SET").frame(width: 36, alignment: .leading)
                Text("WEIGHT × REPS").frame(maxWidth: .infinity, alignment: .leading)
                Text("RIR").frame(width: 48, alignment: .trailing)
            }
            .font(RDFont.sized(11, .bold)).foregroundStyle(RDColor.muted)

            ForEach(Array(exercise.sets.enumerated()), id: \.offset) { index, set in
                let isBestInWorkout = index == breakdown.bestIndex
                HStack(alignment: .firstTextBaseline) {
                    Text("\(index + 1)").font(RDFont.bodyBold()).foregroundStyle(RDColor.muted).frame(width: 36, alignment: .leading)
                    HStack(spacing: 6) {
                        Text("\(formatWeight(set.weightKg ?? 0)) kg × \(set.reps ?? 0)")
                            .font(isBestInWorkout ? RDFont.bodyBold() : RDFont.body())
                            .foregroundStyle(RDColor.ink)
                        if isBestInWorkout {
                            Text(breakdown.isAllTimePR ? "PR" : "BEST")
                                .font(RDFont.sized(11, .bold)).foregroundStyle(RDColor.success)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(RDColor.successTint, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(formatRIR(set.rir)).font(RDFont.body()).foregroundStyle(RDColor.muted).frame(width: 48, alignment: .trailing)
                }
                .padding(.vertical, 6)
                RDRowDivider()
            }

            HStack {
                Text("Volume \(formatWeight(breakdown.volumeKg)) kg").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                Spacer()
                Text("Est. 1RM \(formatWeight(breakdown.bestEpley)) kg").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
    }

    private struct ExerciseBreakdown {
        let volumeKg: Double
        let bestIndex: Int?
        let bestEpley: Double
        let isAllTimePR: Bool
    }

    private func exerciseBreakdown(for exercise: ProgressaExercise) -> ExerciseBreakdown {
        var volume = 0.0
        var bestIndex: Int?
        var bestEpley = 0.0
        for (index, set) in exercise.sets.enumerated() {
            let weight = set.weightKg ?? 0
            let reps = set.reps ?? 0
            volume += weight * Double(reps)
            let estimate = epley1RM(weight: weight, reps: reps)
            if bestIndex == nil || estimate > bestEpley {
                bestEpley = estimate
                bestIndex = index
            }
        }
        let isAllTimePR = bestIndex != nil && bestEpley > historicalBestEpley(for: exercise.name)
        return ExerciseBreakdown(volumeKg: volume, bestIndex: bestIndex, bestEpley: bestEpley, isAllTimePR: isAllTimePR)
    }

    private func historicalBestEpley(for exerciseName: String) -> Double {
        var best = 0.0
        for other in model.logWorkouts where other.id != workout.id {
            guard let exercises = other.progressaDetails?.exercises else { continue }
            for exercise in exercises where exercise.name.caseInsensitiveCompare(exerciseName) == .orderedSame {
                for set in exercise.sets {
                    best = max(best, epley1RM(weight: set.weightKg ?? 0, reps: set.reps ?? 0))
                }
            }
        }
        return best
    }

    private func epley1RM(weight: Double, reps: Int) -> Double {
        guard reps > 0, weight > 0 else { return weight }
        return weight * (1 + Double(reps) / 30.0)
    }

    private func formatWeight(_ kg: Double) -> String {
        kg == kg.rounded() ? "\(Int(kg))" : String(format: "%.1f", kg)
    }

    private func formatRIR(_ rir: Double?) -> String {
        guard let rir else { return "–" }
        return rir == rir.rounded() ? "\(Int(rir))" : String(format: "%.1f", rir)
    }
}
