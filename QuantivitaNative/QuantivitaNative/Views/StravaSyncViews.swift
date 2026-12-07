import SwiftUI

/// Health-mode Strava flows from the redesign handoff: the sync center (replaces the old
/// "Strava uploads" sheet), the per-workout upload sheet with inline exercise-name
/// matching, and the merge sheet for stitching consecutive recordings together.

// MARK: - SyncCenter

struct StravaSyncCenterView: View {
    @EnvironmentObject private var model: AppModel
    @State private var uploadTarget: Workout?
    @State private var mergeCandidate: SplitRunCandidate?

    private var splitRunCandidates: [SplitRunCandidate] { SplitRunCandidate.detect(in: model.displayWorkouts) }
    private var onStravaCount: Int { model.stravaQueue.filter { $0.state == "ready" || $0.state == "existing" }.count }
    private var needsActionWorkouts: [(Workout, StravaQueueItem)] {
        model.displayWorkouts.compactMap { workout in
            guard let item = model.stravaQueue.first(where: { $0.id == workout.id }), item.canUpload else { return nil }
            return (workout, item)
        }
    }
    private var uploadedWorkouts: [(Workout, StravaQueueItem)] {
        model.displayWorkouts.compactMap { workout in
            guard let item = model.stravaQueue.first(where: { $0.id == workout.id }),
                  item.state == "ready" || item.state == "existing" else { return nil }
            return (workout, item)
        }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    counter(value: model.pendingStravaCount, label: "To upload", color: QHAccent.stravaTextOnTint)
                    counter(value: splitRunCandidates.count, label: "To merge", color: QHAccent.primaryTextOnTint)
                    counter(value: onStravaCount, label: "On Strava", color: QHAccent.success)
                }
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            if !needsActionWorkouts.isEmpty || !splitRunCandidates.isEmpty {
                Section {
                    ForEach(needsActionWorkouts, id: \.0.id) { workout, item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(workout.title).font(.system(size: 15, weight: .semibold))
                                Text("\(workout.startTime.formatted(date: .abbreviated, time: .shortened)) · \(item.state == "failed" ? "upload failed" : "ready to upload")")
                                    .font(.system(size: 13)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            QHInlineActionButton(title: "Upload", background: QHAccent.strava, foreground: .white) { uploadTarget = workout }
                        }
                    }
                    ForEach(splitRunCandidates) { candidate in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(candidate.first.title) · 2 parts").font(.system(size: 15, weight: .semibold))
                                Text("\(candidate.first.startTime.formatted(date: .abbreviated, time: .omitted)) · \(candidate.gapMinutes) min gap")
                                    .font(.system(size: 13)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            QHInlineActionButton(title: "Merge", background: QHAccent.primary, foreground: .white) { mergeCandidate = candidate }
                        }
                    }
                } header: {
                    Text("Needs action").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                }
            }

            if !uploadedWorkouts.isEmpty {
                Section {
                    ForEach(uploadedWorkouts, id: \.0.id) { workout, _ in
                        NavigationLink(value: workout) {
                            HStack {
                                Image(systemName: "checkmark").foregroundStyle(QHAccent.success)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workout.title).font(.system(size: 15, weight: .semibold))
                                    Text("\(workout.startTime.formatted(date: .abbreviated, time: .omitted)) · \(workout.source == "healthkit" ? "from Apple Health" : "from Strava")")
                                        .font(.system(size: 13)).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    Text("Uploaded").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                }
            }

            Section {
                if model.progressaConnected {
                    Button { Task { await model.syncProgressa() } } label: {
                        if model.isSyncingProgressa {
                            HStack { ProgressView(); Text("Syncing Progressa…") }
                        } else {
                            Label("Sync Progressa now", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }.disabled(model.isSyncingProgressa)
                }
                Button { Task { await model.forceSyncAllWorkouts() } } label: {
                    Label("Force sync all workouts", systemImage: "arrow.triangle.2.circlepath.circle")
                }.disabled(model.isLoading)
            } header: {
                Text("Settings").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Strava")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .safeAreaInset(edge: .bottom) {
            QHStickyBar {
                QHBigButton(title: "Upload all ready (\(model.pendingStravaCount))", systemImage: "arrow.up", background: QHAccent.strava) {
                    Task { await model.uploadStravaWorkouts(ids: model.stravaQueue.filter(\.canUpload).map(\.id)) }
                }
                .disabled(model.pendingStravaCount == 0 || model.isUploadingStrava)
            }
        }
        .sheet(item: $uploadTarget) { UploadToStravaView(workout: $0).environmentObject(model) }
        .sheet(item: $mergeCandidate) { candidate in
            MergeActivitiesView(first: candidate.first, second: candidate.second).environmentObject(model)
        }
        .task { await model.refreshStravaQueue() }
    }

    private func counter(value: Int, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.system(size: 24, weight: .heavy)).foregroundStyle(color)
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Upload to Strava

struct UploadToStravaView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let workout: Workout

    @State private var includeSummary = true
    @State private var matchChoices: [String: String] = [:]
    @State private var rememberMatch = true
    @State private var uploading = false
    @State private var error: String?

    private var queueItem: StravaQueueItem? { model.stravaQueue.first { $0.id == workout.id } }
    private var unmappedExercises: [String] { queueItem?.unmappedExercises ?? [] }
    private var allMatched: Bool { unmappedExercises.allSatisfy { matchChoices[$0] != nil } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 14) {
                        labeledRow("Title on Strava", value: workout.title)
                        HStack(spacing: 10) {
                            labeledRow("Sport type", value: APIClient.stravaSportLabel(for: workout.typeCode, isTraining: workout.progressaDetails != nil))
                            labeledRow("Who can see", value: "Followers")
                        }
                    }
                    .qhCard()

                    VStack(spacing: 0) {
                        toggleRow(title: "Heart rate & calories", subtitle: "From Apple Watch", isOn: true, enabled: false)
                        Divider()
                        toggleRow(
                            title: "Exercise sets",
                            subtitle: workout.progressaDetails.map { "\($0.exerciseCount) exercises · \($0.totalSets) sets from Progressa" } ?? "No exercise data",
                            isOn: workout.progressaDetails != nil, enabled: false
                        )
                        Divider()
                        toggleRow(title: "Summary in description", subtitle: "Volume, top sets, RIR", isOn: $includeSummary)
                    }
                    .padding(.horizontal, QHSpacing.lg)
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))

                    if !unmappedExercises.isEmpty {
                        VStack(alignment: .leading, spacing: QHSpacing.md) {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.circle").foregroundStyle(QHAccent.strava)
                                Text("\(unmappedExercises.count) exercise\(unmappedExercises.count == 1 ? "" : "s") need\(unmappedExercises.count == 1 ? "s" : "") a Strava match")
                                    .font(.system(size: 15, weight: .bold))
                            }
                            ForEach(unmappedExercises, id: \.self) { name in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("In Progressa").font(.system(size: 13)).foregroundStyle(.secondary)
                                    Text(name).font(.system(size: 15, weight: .semibold))
                                    StravaExerciseMatchPicker(selection: Binding(
                                        get: { matchChoices[name] },
                                        set: { matchChoices[name] = $0 }
                                    ))
                                }
                            }
                            Toggle("Remember this match for next time", isOn: $rememberMatch)
                                .font(.system(size: 14))
                        }
                        .padding(QHSpacing.lg)
                        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous).strokeBorder(Color(uiColor: .systemOrange).opacity(0.5), lineWidth: 2)
                        }
                    }

                    if includeSummary {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Description preview").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                            Text(descriptionPreview).font(.system(size: 14)).lineSpacing(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .qhCard()
                    }

                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding()
                .padding(.bottom, 100)
            }
            .background(QHSurface.background)
            .navigationTitle("Upload to Strava")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                QHStickyBar {
                    QHBigButton(title: "Upload to Strava", systemImage: "arrow.up", background: QHAccent.strava, isLoading: uploading) {
                        Task { await upload() }
                    }
                    .disabled(!unmappedExercises.isEmpty && !allMatched)
                    Text("Creates a new Strava activity. Activities already on Strava stay unchanged.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .task { await model.loadStravaExerciseTypesIfNeeded() }
        }
    }

    private var descriptionPreview: String {
        var lines: [String] = []
        var first = "\(Int(workout.effectiveDurationMinutes)) min"
        if let details = workout.progressaDetails {
            first += " · \(details.totalSets) sets · \(Int(details.totalVolumeKg).formatted()) kg volume"
        }
        lines.append(first)
        if let topSet = topSet { lines.append("Top set: \(topSet)") }
        lines.append("Logged with Quantivita")
        return lines.joined(separator: "\n")
    }

    private var topSet: String? {
        guard let exercises = workout.progressaDetails?.exercises else { return nil }
        var best: (name: String, weight: Double, reps: Int)?
        for exercise in exercises {
            for set in exercise.sets {
                guard let weight = set.totalWeightKg ?? set.weightKg, let reps = set.reps else { continue }
                if best == nil || weight > best!.weight { best = (exercise.name, weight, reps) }
            }
        }
        guard let best else { return nil }
        return "\(best.name) \(Int(best.weight)) kg × \(best.reps)"
    }

    private func upload() async {
        uploading = true
        defer { uploading = false }
        error = nil
        do {
            if rememberMatch {
                for (name, type) in matchChoices { try await model.mapStravaExercise(name: name, to: type) }
            }
            await model.uploadStravaWorkouts(ids: [workout.id])
            if let item = model.stravaQueue.first(where: { $0.id == workout.id }),
               item.state == "failed" || !(item.unmappedExercises ?? []).isEmpty {
                self.error = item.error
                return
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func labeledRow(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 16)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).frame(height: 46)
                .background(Color(uiColor: .systemGray6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Bool, enabled: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                .foregroundStyle(isOn ? QHAccent.strava : .secondary)
        }
        .frame(minHeight: 52)
        .opacity(enabled ? 1 : 0.85)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .tint(QHAccent.strava)
        .frame(minHeight: 52)
    }
}

/// Picker for mapping one free-text Progressa exercise name to Strava's fixed exercise
/// vocabulary — the matching step the Upload screen needs inline.
private struct StravaExerciseMatchPicker: View {
    @EnvironmentObject private var model: AppModel
    @Binding var selection: String?

    var body: some View {
        Menu {
            ForEach(model.stravaExerciseTypes, id: \.self) { type in
                Button(type.replacingOccurrences(of: "_", with: " ").capitalized) { selection = type }
            }
        } label: {
            HStack {
                Text(selection?.replacingOccurrences(of: "_", with: " ").capitalized ?? "Choose…")
                    .foregroundStyle(selection == nil ? .secondary : .primary)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .font(.system(size: 15))
            .padding(.horizontal, 12).frame(height: 46)
            .background(Color(uiColor: .systemGray6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

// MARK: - Merge activities

struct MergeActivitiesView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let first: Workout
    var second: Workout?

    @State private var selectedIds: [String]
    @State private var preview: WorkoutMergePreview?
    @State private var showingAddActivity = false
    @State private var countAsPause = true
    @State private var uploadMerged = true
    @State private var busy = false
    @State private var error: String?

    init(first: Workout, second: Workout?) {
        self.first = first
        self.second = second
        _selectedIds = State(initialValue: [first.id] + (second.map { [$0.id] } ?? []))
    }

    private var selectedWorkouts: [Workout] {
        selectedIds.compactMap { id in model.displayWorkouts.first { $0.id == id } ?? (id == first.id ? first : (id == second?.id ? second : nil)) }
            .sorted { $0.startTime < $1.startTime }
    }
    private var candidates: [Workout] {
        model.displayWorkouts.filter { !selectedIds.contains($0.id) && $0.merge == nil && $0.progressaDetails == nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Text("Stick consecutive recordings together, for example when your watch died or you stopped by accident.")
                        .font(.system(size: 15)).foregroundStyle(Color(uiColor: .darkGray))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: QHSpacing.md) {
                        ForEach(Array(selectedWorkouts.enumerated()), id: \.element.id) { index, workout in
                            HStack(spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 28, height: 28)
                                    .background(index == 0 ? QHAccent.primary : QHAccent.primary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workout.title).font(.system(size: 15, weight: .semibold))
                                    Text("\(workout.startTime.formatted(date: .omitted, time: .shortened)) – \(workoutEnd(workout).formatted(date: .omitted, time: .shortened)) · \(workout.sourceName ?? workout.source)")
                                        .font(.system(size: 13)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                VStack(alignment: .trailing, spacing: 2) {
                                    if workout.distanceAvailable != false, workout.distanceMeters > 0 {
                                        Text("\((workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(1)))) km").font(.system(size: 15, weight: .bold))
                                    }
                                    Text("\(Int(workout.effectiveDurationMinutes)) min").font(.system(size: 12)).foregroundStyle(.secondary)
                                }
                            }
                            if index < selectedWorkouts.count - 1 {
                                HStack {
                                    Text("Gap").font(.system(size: 13)).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(gapLabel(between: workout, and: selectedWorkouts[index + 1]))
                                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(QHAccent.primaryTextOnTint)
                                }.padding(.leading, 40)
                            }
                        }
                        Button { showingAddActivity = true } label: {
                            Label("Add another activity", systemImage: "plus").font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .qhCard()

                    if selectedWorkouts.count == 2 {
                        VStack(alignment: .leading, spacing: QHSpacing.md) {
                            Text("What to do with the gap").font(.system(size: 15, weight: .bold))
                            HStack(spacing: 4) {
                                gapOption(title: "Count as pause", isOn: countAsPause) { countAsPause = true }
                                gapOption(title: "Remove gap", isOn: !countAsPause) { countAsPause = false }
                            }
                            .padding(4)
                            .background(QHSurface.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            Text(countAsPause
                                 ? "Elapsed time \(elapsedLabel) min, moving time \(movingLabel) min. Strava shows it as one run with a pause."
                                 : "The second part starts right where the first ended. Total time \(movingLabel) min.")
                                .font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        .qhCard()
                    }

                    if let preview {
                        VStack(alignment: .leading, spacing: QHSpacing.md) {
                            Text("Merged result").font(.system(size: 13, weight: .semibold)).foregroundStyle(QHAccent.primaryTextOnTint).textCase(.uppercase)
                            Text(preview.workout.title).font(.system(size: 20, weight: .bold))
                            HStack(spacing: 8) {
                                if preview.workout.distanceAvailable != false, preview.workout.distanceMeters > 0 {
                                    resultStat("\((preview.workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(1)))) km", "Distance")
                                }
                                resultStat("\(countAsPause ? elapsedLabel : movingLabel) min", countAsPause ? "Moving · \(elapsedLabel) elapsed" : "Total time")
                            }
                            ForEach(preview.warnings, id: \.self) { Text($0).font(.footnote).foregroundStyle(.orange) }
                        }
                        .padding(QHSpacing.lg)
                        .background(QHAccent.primaryTint, in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
                    }

                    Toggle(isOn: $uploadMerged) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Upload merged run to Strava").font(.system(size: 15, weight: .semibold))
                            Text("The parts were never uploaded").font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                    }
                    .tint(QHAccent.primary)
                    .padding(QHSpacing.lg)
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))

                    if let error { Text(error).foregroundStyle(.red) }
                }
                .padding()
                .padding(.bottom, 100)
            }
            .background(QHSurface.background)
            .navigationTitle("Merge activities")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                QHStickyBar {
                    QHBigButton(title: "Merge \(selectedWorkouts.count) activities", systemImage: "link", background: QHAccent.primary, isLoading: busy) {
                        Task { await confirmMerge() }
                    }
                    .disabled(selectedWorkouts.count < 2 || busy)
                    Text("The original recordings stay in Apple Health. You can split them again later.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .sheet(isPresented: $showingAddActivity) {
                NavigationStack {
                    List(candidates) { workout in
                        Button { selectedIds.append(workout.id); showingAddActivity = false } label: {
                            VStack(alignment: .leading) {
                                Text(workout.title)
                                Text(workout.startTime.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .navigationTitle("Add activity")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingAddActivity = false } } }
                }
            }
            .task(id: selectedIds) { await loadPreview() }
        }
    }

    private func workoutEnd(_ workout: Workout) -> Date {
        workout.startTime.addingTimeInterval((workout.elapsedDurationMinutes ?? workout.durationMinutes) * 60)
    }
    private func gapLabel(between a: Workout, and b: Workout) -> String {
        let minutes = max(0, Int(b.startTime.timeIntervalSince(workoutEnd(a)) / 60))
        return "\(minutes) min"
    }
    private var elapsedLabel: String {
        guard let preview else { return "0" }
        let elapsed = preview.workout.elapsedDurationMinutes ?? preview.workout.durationMinutes
        return "\(Int(elapsed))"
    }
    private var movingLabel: String { preview.map { "\(Int($0.workout.durationMinutes))" } ?? "0" }

    private func resultStat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 20, weight: .bold))
            Text(label).font(.system(size: 12)).foregroundStyle(Color(uiColor: .darkGray))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func gapOption(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity).frame(height: 40)
        }
        .foregroundStyle(isOn ? .primary : .secondary)
        .background(isOn ? Color(uiColor: .systemBackground) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func loadPreview() async {
        guard selectedIds.count >= 2 else { preview = nil; return }
        do { preview = try await model.previewWorkoutMerge(ids: selectedIds, strategy: "concatenate") }
        catch { self.error = error.localizedDescription }
    }

    private func confirmMerge() async {
        busy = true; defer { busy = false }
        error = nil
        do {
            try await model.confirmWorkoutMerge(ids: selectedIds, strategy: "concatenate")
            if uploadMerged, let merged = model.displayWorkouts.first(where: { Set($0.merge?.sourceWorkoutIds ?? []) == Set(selectedIds) }) {
                await model.uploadStravaWorkouts(ids: [merged.id])
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private extension APIClient {
    /// Display-only sport label (the real upload always derives Strava's sport type
    /// server-side from the workout's typeCode — see strava-sync.js's stravaSport).
    static func stravaSportLabel(for typeCode: Int, isTraining: Bool) -> String {
        if isTraining { return "Weight Training" }
        switch typeCode {
        case 1: return "Run"
        case 2: return "Walk"
        case 3: return "Ride"
        case 4: return "Swim"
        default: return "Workout"
        }
    }
}
