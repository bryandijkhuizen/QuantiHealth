import SwiftUI

/// Detail: stats grid, "Where this workout lives", exercises summary, sticky upload/merge bar.
struct RDWorkoutDetailScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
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

    private var queueItem: StravaQueueItem? { model.stravaQueue.first { $0.id == workout.id } }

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
                RDButton(title: "Upload to Strava", systemImage: "arrow.up", style: .strava, size: .large) {
                    uploadTarget = workout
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
            RDLinkStatusRow(kind: .strava, title: "Strava", status: stravaStatusText, statusColor: stravaStatusColor)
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

    private var stravaStatusText: String {
        switch queueItem?.state {
        case "ready", "existing": return "On Strava"
        case "failed": return "Upload failed"
        case "processing", "uncertain": return "Checking Strava…"
        case "blocked": return "Needs review"
        default: return "Not uploaded"
        }
    }
    private var stravaStatusColor: Color {
        queueItem?.state == "ready" || queueItem?.state == "existing" ? RDColor.success : RDColor.stravaTintText
    }

    private var exercisesCard: some View {
        Group {
            if let details = workout.progressaDetails {
                RDCard {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Exercises").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                        Spacer()
                        Text("\(details.exerciseCount) exercises · \(details.totalSets) sets").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    ForEach(showAllExercises ? details.exercises : Array(details.exercises.prefix(3))) { exercise in
                        HStack {
                            Text(exercise.name).font(RDFont.body()).foregroundStyle(RDColor.ink)
                            Spacer()
                            Text("\(exercise.sets.count) sets").font(RDFont.body()).foregroundStyle(RDColor.muted)
                        }
                    }
                    if !showAllExercises, details.exercises.count > 3 {
                        Button("Show all \(details.exercises.count)") { showAllExercises = true }
                            .font(RDFont.bodyBold())
                    }
                }
            }
        }
    }
}
