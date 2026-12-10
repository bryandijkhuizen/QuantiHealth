import SwiftUI

/// SyncCenter: counters, needs-action list (upload/merge), uploaded list, settings,
/// sticky "Upload all ready (n)".
struct RDSyncCenterScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var uploadTarget: Workout?
    @State private var mergeCandidate: SplitRunCandidate?
    @State private var showExerciseMatches = false
    @State private var showEmptyMerge = false
    @State private var uploadingAll = false

    private var splitRunCandidates: [SplitRunCandidate] {
        guard model.suggestMergesEnabled else { return [] }
        return SplitRunCandidate.detect(in: model.displayWorkouts, stravaQueue: model.stravaQueue)
            .filter { !model.dismissedSplitRunSuggestionIds.contains($0.id) }
    }
    private var needsUpload: [StravaQueueItem] { model.stravaQueue.filter(\.canUpload) }
    private var onStravaCount: Int { model.displayWorkouts.count - needsUpload.count - splitRunCandidates.count * 2 }

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                HStack(spacing: RDSpacing.sm) {
                    counterTile(value: needsUpload.count, label: "To upload", color: RDColor.stravaTintText)
                    counterTile(value: splitRunCandidates.count, label: "To merge", color: RDColor.primaryTintText)
                    counterTile(value: max(0, onStravaCount), label: "On Strava", color: RDColor.success)
                }

                if !needsUpload.isEmpty || !splitRunCandidates.isEmpty {
                    RDSectionHeader(title: "Needs action")
                    RDListCard {
                        ForEach(Array(needsUpload.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { RDRowDivider() }
                            // Same action titles as every other screen's status row
                            // (StravaUploadService.status) — "Retry" for a failed upload,
                            // "Upload" otherwise, instead of always saying "Upload".
                            let actionTitle = item.state == "failed" ? "Retry" : "Upload"
                            needsActionRow(title: item.title, subtitle: subtitleText(item), actionTitle: actionTitle, actionStyle: .strava) {
                                if let workout = model.displayWorkouts.first(where: { $0.id == item.id }) { uploadTarget = workout }
                            }
                        }
                        ForEach(splitRunCandidates) { candidate in
                            if !needsUpload.isEmpty || candidate.id != splitRunCandidates.first?.id { RDRowDivider() }
                            needsActionRow(
                                title: "\(candidate.first.kindLabel) · 2 parts",
                                subtitle: "\(candidate.first.startTime.formatted(.dateTime.day().month(.abbreviated))) · \(candidate.gapMinutes) min gap",
                                actionTitle: "Merge", actionStyle: .primary
                            ) { mergeCandidate = candidate }
                        }
                    }
                }

                if !uploadedWorkouts.isEmpty {
                    RDSectionHeader(title: "Uploaded")
                    RDListCard {
                        ForEach(Array(uploadedWorkouts.enumerated()), id: \.element.id) { index, workout in
                            if index > 0 { RDRowDivider() }
                            NavigationLink(value: RDHealthRoute.workoutDetail(workout)) {
                                HStack(spacing: RDSpacing.md) {
                                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(RDColor.success)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(workout.progressaWorkoutTitle ?? workout.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                        Text(uploadedSubtitle(workout)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, RDSpacing.lg)
                                .padding(.vertical, RDSpacing.xs)
                            }
                        }
                    }
                }

                RDListCard {
                    Button { showEmptyMerge = true } label: {
                        settingsRow(title: "Merge activities", trailing: "›")
                    }
                    RDRowDivider()
                    Button { showExerciseMatches = true } label: {
                        settingsRow(title: "Exercise name matches", trailing: "›")
                    }
                    RDRowDivider()
                    settingsRow(title: "Auto-upload new workouts", trailing: "Off ›")
                    RDRowDivider()
                    Toggle(isOn: $model.suggestMergesEnabled) {
                        settingsRowLabel(title: "Suggest merges")
                    }
                    .tint(RDColor.primary)
                    .padding(.horizontal, RDSpacing.lg)
                    .frame(minHeight: 52)
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
        }
        .background(RDColor.background)
        .navigationTitle("Strava")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            RDBottomActionBar {
                RDButton(title: "Upload all ready (\(needsUpload.count))", systemImage: "arrow.up", style: .strava, size: .large, isLoading: uploadingAll) {
                    Task {
                        uploadingAll = true
                        await model.uploadStravaWorkouts(ids: needsUpload.map(\.id))
                        uploadingAll = false
                    }
                }
                .disabled(needsUpload.isEmpty || uploadingAll)
            }
        }
        .sheet(item: $uploadTarget) { workout in RDUploadScreen(workout: workout) }
        .sheet(item: $mergeCandidate) { candidate in RDMergeScreen(initial: [candidate.first, candidate.second]) }
        .sheet(isPresented: $showEmptyMerge) { RDMergeScreen() }
        .sheet(isPresented: $showExerciseMatches) { RDPlaceholderScreen(title: "Exercise name matches", message: "Saved Strava matches, built alongside Fase 5's exercise editor.") }
        .task { await model.refreshStravaQueue() }
    }

    private var uploadedWorkouts: [Workout] {
        let pendingIds = Set(needsUpload.map(\.id) + splitRunCandidates.flatMap { [$0.first.id, $0.second.id] })
        return model.displayWorkouts.filter { !pendingIds.contains($0.id) }.prefix(10).map { $0 }
    }

    private func counterTile(value: Int, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.system(size: 24, weight: .heavy)).foregroundStyle(color)
            Text(label).font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RDSpacing.md)
        .background(RDColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous))
    }

    private func needsActionRow(title: String, subtitle: String, actionTitle: String, actionStyle: RDButton.Style, action: @escaping () -> Void) -> some View {
        HStack(spacing: RDSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                Text(subtitle).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            Spacer()
            RDButton(title: actionTitle, style: actionStyle, size: .small, fillWidth: false, action: action)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.vertical, RDSpacing.xs)
    }

    private func settingsRowLabel(title: String) -> some View {
        Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
    }

    private func settingsRow(title: String, trailing: String) -> some View {
        HStack {
            Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Spacer()
            Text(trailing).font(RDFont.body()).foregroundStyle(RDColor.muted)
        }
        .padding(.horizontal, RDSpacing.lg)
        .frame(minHeight: 52)
    }

    private func subtitleText(_ item: StravaQueueItem) -> String {
        let day = (item.startDate.map { Calendar.current.isDateInToday($0) ? "Today" : $0.formatted(.dateTime.day().month(.abbreviated)) }) ?? ""
        let time = item.startDate.map { $0.formatted(date: .omitted, time: .shortened) } ?? ""
        let unmapped = item.unmappedExercises?.count ?? 0
        if item.state == "failed", let error = item.error, !error.isEmpty {
            return "\(day) \(time) · \(error)"
        }
        return unmapped > 0 ? "\(day) \(time) · \(unmapped) exercise\(unmapped == 1 ? "" : "s") to match" : "\(day) \(time)"
    }

    private func uploadedSubtitle(_ workout: Workout) -> String {
        let day = Calendar.current.isDateInToday(workout.startTime) ? "Today" : workout.startTime.formatted(.dateTime.day().month(.abbreviated))
        let time = workout.startTime.formatted(date: .omitted, time: .shortened)
        return workout.source == "strava" ? "\(day) \(time) · from Strava" : "\(day) \(time) · uploaded"
    }

}
