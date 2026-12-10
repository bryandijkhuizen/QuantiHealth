import SwiftUI

/// Detail: stats grid, "Where this workout lives", full per-exercise set breakdown (weight ×
/// reps × RIR, BEST/PR badges, volume, estimated 1RM via Epley — docs/design/plans/screens/
/// Detail.dc.html), sticky upload/merge bar. Entirely computed from this workout's own logged
/// sets plus `model.displayWorkouts` history; adds no new storage. Design deviation: the mock
/// shows a dumbbell exercise's footer as "Weight per dumbbell" instead of an Est. 1RM, and omits
/// its BEST badge — that needs an equipment-type flag the logged data doesn't carry, so every
/// exercise here gets the same volume + Est. 1RM footer and badge logic regardless of equipment.
struct RDWorkoutDetailScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let workout: Workout

    @State private var showAllExercises = false
    @State private var uploadTarget: Workout?
    @State private var showMerge = false
    @State private var unmappedExerciseNames: [String] = []

    /// This workout's split-run partner, if the log's gap heuristic found one — so the
    /// generic "Merge with previous or next" button starts pre-filled instead of empty.
    private var splitRunPartner: Workout? {
        let candidate = SplitRunCandidate.detect(in: model.displayWorkouts).first { $0.first.id == workout.id || $0.second.id == workout.id }
        return candidate.map { $0.first.id == workout.id ? $0.second : $0.first }
    }

    private var stravaStatus: StravaUploadService.Status { StravaUploadService.status(forWorkoutId: workout.id, in: model.stravaQueue) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(dateLabel).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Text(workout.progressaWorkoutTitle ?? workout.title).font(RDFont.title()).foregroundStyle(RDColor.ink)
                }
                .padding(.top, RDSpacing.xs)

                RDCard { RDStatGrid(tiles: statTiles) }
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
        }
        .safeAreaInset(edge: .bottom) {
            RDBottomActionBar {
                if let actionTitle = stravaStatus.actionTitle {
                    RDButton(title: actionTitle, systemImage: "arrow.up", style: .strava, size: .large) {
                        uploadTarget = workout
                    }
                } else if let activityURL = stravaStatus.activityURL {
                    RDButton(title: "View on Strava", systemImage: "arrow.up.right", style: .strava, size: .large) {
                        openURL(activityURL)
                    }
                }
                RDButton(title: "Merge with previous or next activity", systemImage: "arrow.triangle.merge", style: .tint, size: .medium) {
                    showMerge = true
                }
            }
        }
        .sheet(item: $uploadTarget) { workout in RDUploadScreen(workout: workout) }
        .sheet(isPresented: $showMerge) { RDMergeScreen(first: workout, second: splitRunPartner) }
        .task {
            await model.refreshStravaQueue()
            let names = workout.progressaDetails?.exercises.map(\.name) ?? []
            let resolved = await model.checkStravaExerciseMappings(names: names)
            unmappedExerciseNames = names.filter { resolved[$0] == nil }
        }
    }

    private var dateLabel: String {
        let day = Calendar.current.isDateInToday(workout.startTime) ? "Today, " + workout.startTime.formatted(.dateTime.day().month(.wide)) : workout.startTime.formatted(.dateTime.day().month(.wide))
        let time = workout.startTime.formatted(date: .omitted, time: .shortened)
        let source = workout.sourceName ?? "Apple Watch"
        return "\(day) · \(time) · \(source)"
    }

    private var statTiles: [RDStatTile] {
        [
            RDStatTile(value: "\(Int(workout.effectiveDurationMinutes)) min", label: "Duration", valueSize: 24),
            RDStatTile(value: "\(Int(workout.effectiveEnergyKcal))", label: "Energy", valueSuffix: "kcal", valueSize: 24),
            RDStatTile(value: workout.averageHeartRate > 0 ? "\(Int(workout.averageHeartRate))" : "—", label: "Avg heart rate", valueSuffix: "bpm", valueSize: 24),
            RDStatTile(value: workout.maxHeartRate > 0 ? "\(Int(workout.maxHeartRate))" : "—", label: "Max heart rate", valueSuffix: "bpm", valueSize: 24),
        ]
    }

    private var whereThisLivesCard: some View {
        RDCard {
            RDSectionHeader(title: "Where this workout lives").padding(.horizontal, 0)
            RDLinkStatusRow(kind: .health, title: "Apple Health", status: "Source", statusColor: RDColor.success)
            if let details = workout.progressaDetails {
                RDLinkStatusRow(kind: .progressa, title: "Progressa", status: "Linked · \(details.exerciseCount) exercises", statusColor: RDColor.success)
            }
            if let activityURL = stravaStatus.activityURL {
                Button { openURL(activityURL) } label: {
                    RDLinkStatusRow(kind: .strava, title: "Strava", status: stravaStatus.chipText, statusColor: RDColor.success)
                }
                .buttonStyle(.plain)
            } else {
                RDLinkStatusRow(kind: .strava, title: "Strava", status: stravaStatus.chipText, statusColor: RDColor.stravaTintText)
            }
            if !unmappedExerciseNames.isEmpty {
                Text("\(unmappedExerciseNames.count) exercise\(unmappedExerciseNames.count == 1 ? "" : "s") need\(unmappedExerciseNames.count == 1 ? "s" : "") a Strava name before sets can be included. You can fix it in the upload screen.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.warningText)
                    .padding(RDSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RDColor.warningTint)
                    .clipShape(RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous))
            }
        }
    }

    private var exercisesCard: some View {
        Group {
            if let details = workout.progressaDetails {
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
                                .font(RDFont.bodyBold()).foregroundStyle(RDColor.primary)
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
    /// `model.displayWorkouts` history, no new storage. BEST marks this workout's own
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
            .font(.system(size: 11, weight: .bold)).foregroundStyle(RDColor.muted)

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
                                .font(.system(size: 11, weight: .bold)).foregroundStyle(RDColor.success)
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
        for other in model.displayWorkouts where other.id != workout.id {
            guard let exercises = other.progressaDetails?.exercises else { continue }
            for exercise in exercises where exercise.name.caseInsensitiveCompare(exerciseName) == .orderedSame {
                for set in exercise.sets {
                    best = max(best, epley1RM(weight: set.weightKg ?? 0, reps: set.reps ?? 0))
                }
            }
        }
        return best
    }

    private func formatWeight(_ kg: Double) -> String {
        kg == kg.rounded() ? "\(Int(kg))" : String(format: "%.1f", kg)
    }

    private func formatRIR(_ rir: Double?) -> String {
        guard let rir else { return "–" }
        return rir == rir.rounded() ? "\(Int(rir))" : String(format: "%.1f", rir)
    }
}
