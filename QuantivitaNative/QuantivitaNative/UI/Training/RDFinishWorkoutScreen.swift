import SwiftUI

/// FinishWorkout: summary stats, personal bests, linked Apple Health workout, "Ready for
/// Strava" preview. Buttons: Save & upload to Strava (orange) / Save without uploading.
struct RDFinishWorkoutScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var saving = false
    @State private var confirmEmptyFinish = false
    @State private var pendingUpload = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(session.startedAt.formatted(date: .abbreviated, time: .shortened)) – \(Date().formatted(date: .omitted, time: .shortened))")
                        .font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    Text("Workout complete").font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking()
                }
                .padding(.top, RDSpacing.xs)

                RDCard { RDStatGrid(tiles: [
                    RDStatTile(value: "\(elapsedMinutes)", label: "Duration", valueSuffix: "min", valueSize: 24),
                    RDStatTile(value: "\(Int(session.totalVolumeKg).formatted())", label: "Volume", valueSuffix: "kg", valueSize: 24),
                    RDStatTile(value: "\(session.exercises.count)", label: "Exercises", valueSize: 24),
                    RDStatTile(value: "\(session.totalSetsLogged)", label: "Sets", valueSize: 24),
                ], columns: 2) }

                if !personalBests.isEmpty {
                    RDCard {
                        Text("New personal best").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                        ForEach(personalBests, id: \.name) { best in
                            HStack {
                                Text(best.name).font(RDFont.body()).foregroundStyle(RDColor.ink)
                                Spacer()
                                Text(best.detail).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                            }
                        }
                    }
                }

                RDCard {
                    HStack(spacing: RDSpacing.md) {
                        Image(systemName: "heart.fill").foregroundStyle(RDColor.health)
                        Text("Linked to Apple Health").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                        Spacer()
                    }
                    Text("\(session.workout?.title ?? "Workout") \(session.startedAt.formatted(date: .omitted, time: .shortened))–\(Date().formatted(date: .omitted, time: .shortened))")
                        .font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                }

                RDCard(background: RDColor.stravaTint) {
                    HStack(spacing: RDSpacing.md) {
                        Image(systemName: "arrow.up").foregroundStyle(RDColor.strava)
                        Text("Ready for Strava").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                        Spacer()
                    }
                    Text("“\(session.workout?.title ?? "Workout")” · \(session.exercises.count) exercises · \(session.totalSetsLogged) sets included")
                        .font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                }

                if session.totalSetsLogged == 0 {
                    RDUnavailableNotice(text: "No sets logged yet — finishing now saves an empty workout.")
                }
                if let error = session.error {
                    VStack(alignment: .leading, spacing: RDSpacing.xs) {
                        Text(error).font(RDFont.caption()).foregroundStyle(RDColor.destructive)
                        Button("Retry") { Task { await save(uploadToStrava: pendingUpload) } }
                            .font(RDFont.captionBold())
                    }
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 130)
        }
        .background(RDColor.background)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Keep training") { path.removeLast() } }
        }
        .safeAreaInset(edge: .bottom) {
            RDBottomActionBar {
                RDButton(title: "Save & upload to Strava", systemImage: "arrow.up", style: .strava, size: .large, isLoading: saving) {
                    confirmOrSave(uploadToStrava: true)
                }
                RDButton(title: "Save without uploading", style: .outline, size: .medium) {
                    confirmOrSave(uploadToStrava: false)
                }
            }
        }
        .confirmationDialog("Finish with no sets logged?", isPresented: $confirmEmptyFinish, titleVisibility: .visible) {
            Button("Finish anyway") { Task { await save(uploadToStrava: pendingUpload) } }
            Button("Keep training", role: .cancel) {}
        }
    }

    private func confirmOrSave(uploadToStrava: Bool) {
        // Remembered beyond the empty-sets confirmation path too, so a Retry after a finish
        // failure resends with whichever button (Strava or not) the user actually pressed.
        pendingUpload = uploadToStrava
        guard session.totalSetsLogged == 0 else {
            Task { await save(uploadToStrava: uploadToStrava) }
            return
        }
        confirmEmptyFinish = true
    }

    private var elapsedMinutes: Int { max(0, Int(Date().timeIntervalSince(session.startedAt) / 60)) }

    private struct PersonalBest { let name: String; let detail: String }
    private var personalBests: [PersonalBest] {
        session.exercises.compactMap { exercise in
            guard let best = exercise.sets.filter({ $0.serverId != nil }).max(by: { $0.weightKg < $1.weightKg }), best.weightKg > 0 else { return nil }
            return PersonalBest(name: exercise.name, detail: "\(Int(best.weightKg)) kg × \(best.reps)")
        }
    }

    private func save(uploadToStrava: Bool) async {
        saving = true; defer { saving = false }
        // The workout to upload, captured before finish() resets the session on success.
        let workout = session.workout
        workoutSaveLog.notice("RDFinishWorkoutScreen.save: uploadToStrava \(uploadToStrava)")
        guard await session.finish(model: model) else { return } // session.error now holds why; UI shows it + Retry.
        if uploadToStrava, let workout {
            workoutSaveLog.notice("RDFinishWorkoutScreen.save: finish confirmed, starting Strava upload")
            await model.refreshStravaQueue()
            if let matched = model.displayWorkouts.first(where: { $0.externalWorkoutId == workout.id || $0.progressaWorkoutTitle == workout.title }) {
                await model.uploadStravaWorkouts(ids: [matched.id])
            }
        }
        workoutSaveLog.notice("RDFinishWorkoutScreen.save: popping navigation path back to Today")
        path.removeLast(path.count)
    }
}
