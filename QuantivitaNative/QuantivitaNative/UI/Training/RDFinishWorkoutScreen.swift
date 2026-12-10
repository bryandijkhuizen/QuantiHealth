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
                        Text(healthTitle).font(RDFont.headline()).foregroundStyle(RDColor.ink)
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
                if let error = session.error { Text(error).font(RDFont.caption()).foregroundStyle(RDColor.destructive) }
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
        guard session.totalSetsLogged == 0 else {
            Task { await save(uploadToStrava: uploadToStrava) }
            return
        }
        pendingUpload = uploadToStrava
        confirmEmptyFinish = true
    }

    private var elapsedMinutes: Int { max(0, Int(Date().timeIntervalSince(session.startedAt) / 60)) }

    /// "Saved to Apple Health · avg 109 bpm · 205 kcal" once the live workout recorded
    /// data (watch or iPhone fallback); otherwise the plain "Linked to Apple Health" text
    /// this screen always showed before the HealthKit live-workouts feature.
    private var healthTitle: String {
        let mirroring = PhoneWorkoutMirroringService.shared
        guard mirroring.isRecordingOnWatch || mirroring.isRecordingOnPhone else { return "Linked to Apple Health" }
        var parts = ["Saved to Apple Health"]
        if let bpm = mirroring.heartRateBpm { parts.append("avg \(Int(bpm)) bpm") }
        if mirroring.activeEnergyKcal > 0 { parts.append("\(Int(mirroring.activeEnergyKcal)) kcal") }
        return parts.joined(separator: " · ")
    }

    private struct PersonalBest { let name: String; let detail: String }
    private var personalBests: [PersonalBest] {
        session.exercises.compactMap { exercise in
            guard let best = exercise.sets.filter({ $0.serverId != nil }).max(by: { $0.weightKg < $1.weightKg }), best.weightKg > 0 else { return nil }
            return PersonalBest(name: exercise.name, detail: "\(Int(best.weightKg)) kg × \(best.reps)")
        }
    }

    private func save(uploadToStrava: Bool) async {
        saving = true; defer { saving = false }
        await PhoneWorkoutMirroringService.shared.finish()
        // Unconditional, regardless of how this screen was reached (Finish button or the
        // watch-End auto-navigation): without this, the next Start hits the server's
        // one-active-workout-per-user constraint, since nothing else ever sets end_time.
        if let workoutId = session.workout?.id {
            await model.finishTrainingWorkout(workoutId)
        }
        await model.refreshTrainingWorkouts()
        await refreshHealthUntilLinked()
        if uploadToStrava, let workout = session.workout {
            await model.refreshStravaQueue()
            if let matched = model.displayWorkouts.first(where: { $0.externalWorkoutId == workout.id || $0.progressaWorkoutTitle == workout.title }) {
                await model.uploadStravaWorkouts(ids: [matched.id])
            }
        }
        session.reset()
        path.removeLast(path.count)
    }

    /// syncProgressa() alone only re-fetches Progressa's own workout list and re-ingests
    /// whatever was already in `workouts` — it never re-queries HealthKit, so the HKWorkout
    /// finish() just saved (on the watch, for the mirrored case) was never in `workouts` to
    /// begin with, and never reached Progressa/the homeserver no matter how long you waited.
    /// refreshHealth() re-queries HealthKit first, which is what actually picks up the new
    /// workout — but the watch's just-saved sample still has to cross-device-sync to this
    /// iPhone's own HealthKit store first, which isn't instant. Retries briefly rather than
    /// giving up after one query that's likely too early.
    private func refreshHealthUntilLinked() async {
        guard let workoutId = session.workout?.id else {
            await model.refreshHealth()
            return
        }
        for attempt in 0..<4 {
            await model.refreshHealth()
            let linked = model.displayWorkouts.first { $0.externalWorkoutId == workoutId }?.healthActivityLink != nil
            if linked || attempt == 3 { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }
}
