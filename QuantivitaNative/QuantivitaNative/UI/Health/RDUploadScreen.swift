import SwiftUI

/// Upload: title/visibility, HR & calories / exercise sets / description-summary toggles,
/// inline Strava exercise matching, description preview. Every toggle here is real: Fase 3
/// extended POST .../strava/upload (and the strength-JSON builder) to honor them server-side.
struct RDUploadScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let workout: Workout

    @State private var title: String
    @State private var visibility: String = "followers_only"
    @State private var includeHeartRateAndCalories = true
    @State private var includeExerciseSets: Bool
    @State private var includeSummary = true
    @State private var matchChoices: [String: String] = [:]
    @State private var rememberMatch = true
    @State private var unmappedExerciseNames: [String] = []
    @State private var uploading = false
    @State private var errorMessage: String?

    init(workout: Workout) {
        self.workout = workout
        _title = State(initialValue: workout.progressaWorkoutTitle ?? workout.title)
        _includeExerciseSets = State(initialValue: workout.progressaDetails != nil)
    }

    private var allMatched: Bool { unmappedExerciseNames.allSatisfy { matchChoices[$0] != nil } }
    private var canUpload: Bool { unmappedExerciseNames.isEmpty || allMatched }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: RDSpacing.md) {
                    RDCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Title on Strava").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                            TextField("Title", text: $title)
                                .font(RDFont.body())
                                .padding(.horizontal, 12).frame(height: 46)
                                .background(rdColor(0xFAFAFC))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(rdColor(0xD8D8DE)))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Sport type").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                                Text(sportTypeLabel).font(RDFont.body()).foregroundStyle(RDColor.ink)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10).frame(height: 46)
                                    .background(RDColor.background)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Who can see").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                                Picker("", selection: $visibility) {
                                    Text("Everyone").tag("everyone")
                                    Text("Followers").tag("followers_only")
                                    Text("Only me").tag("only_me")
                                }
                                .pickerStyle(.menu)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 6).frame(height: 46)
                                .background(RDColor.background)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }

                    RDListCard {
                        toggleRow(title: "Heart rate & calories", subtitle: "From Apple Watch", isOn: $includeHeartRateAndCalories)
                        if workout.progressaDetails != nil {
                            RDRowDivider()
                            toggleRow(
                                title: "Exercise sets",
                                subtitle: workout.progressaDetails.map { "\($0.exerciseCount) exercises · \($0.totalSets) sets from Progressa" } ?? "",
                                isOn: $includeExerciseSets
                            )
                        }
                        RDRowDivider()
                        toggleRow(title: "Summary in description", subtitle: "Volume, top sets", isOn: $includeSummary)
                    }

                    if !unmappedExerciseNames.isEmpty {
                        unmappedCard
                    }

                    if includeSummary {
                        RDCard {
                            RDSectionHeader(title: "Description preview").padding(.horizontal, 0)
                            Text(descriptionPreview).font(RDFont.body()).foregroundStyle(RDColor.ink.opacity(0.85))
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage).font(RDFont.caption()).foregroundStyle(RDColor.destructive)
                    }
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
                .padding(.bottom, 120)
            }
            .background(RDColor.background)
            .navigationTitle("Upload to Strava")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                RDBottomActionBar {
                    RDButton(title: "Upload to Strava", systemImage: "arrow.up", style: .strava, size: .large, isLoading: uploading) {
                        Task { await upload() }
                    }
                    .disabled(!canUpload || uploading)
                    Text("Creates a new Strava activity. Activities already on Strava stay unchanged.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted).multilineTextAlignment(.center)
                }
            }
            .task {
                await model.refreshStravaQueue()
                await model.loadStravaExerciseTypesIfNeeded()
                let names = workout.progressaDetails?.exercises.map(\.name) ?? []
                let resolved = await model.checkStravaExerciseMappings(names: names)
                unmappedExerciseNames = names.filter { (resolved[$0] ?? nil) == nil }
            }
        }
    }

    private var sportTypeLabel: String {
        workout.progressaDetails != nil ? "Weight Training" : workoutKindLabel
    }
    private var workoutKindLabel: String {
        switch workout.typeCode {
        case 1: return "Run"
        case 2: return "Walk"
        case 3: return "Ride"
        case 4: return "Swim"
        case 8: return "Hike"
        default: return "Workout"
        }
    }

    private var unmappedCard: some View {
        RDCard {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(RDColor.strava)
                Text("\(unmappedExerciseNames.count) exercise\(unmappedExerciseNames.count == 1 ? "" : "s") need\(unmappedExerciseNames.count == 1 ? "s" : "") a Strava match")
                    .font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            }
            ForEach(unmappedExerciseNames, id: \.self) { name in
                VStack(alignment: .leading, spacing: 6) {
                    Text("In Progressa").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Text(name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("Upload to Strava as").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    RDStravaExercisePickerField(
                        exerciseName: name,
                        muscleGroup: workout.progressaDetails?.exercises.first { $0.name == name }?.muscleGroup.flatMap { RDMuscleGroup(rawValue: $0) },
                        options: model.stravaExerciseTypes,
                        selection: Binding(get: { matchChoices[name] }, set: { matchChoices[name] = $0 })
                    )
                }
            }
            Toggle("Remember this match for next time", isOn: $rememberMatch).font(RDFont.caption())
        }
        .overlay(RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous).strokeBorder(RDColor.strava.opacity(0.4), lineWidth: 2))
    }

    private var descriptionPreview: String {
        var lines: [String] = []
        var first = "\(Int(workout.effectiveDurationMinutes)) min"
        if let details = workout.progressaDetails { first += " · \(details.totalSets) sets · \(Int(details.totalVolumeKg)) kg volume" }
        lines.append(first)
        if let topSet { lines.append("Top set: \(topSet)") }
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

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                if !subtitle.isEmpty { Text(subtitle).font(RDFont.caption()).foregroundStyle(RDColor.muted) }
            }
        }
        .tint(RDColor.strava)
        .padding(.horizontal, RDSpacing.lg)
        .frame(minHeight: 52)
    }

    private func upload() async {
        uploading = true
        defer { uploading = false }
        errorMessage = nil
        if rememberMatch {
            for (name, type) in matchChoices { try? await model.mapStravaExercise(name: name, to: type) }
        }
        let options = StravaUploadOptions(
            title: title, visibility: visibility, sportType: nil,
            includeHeartRateAndCalories: includeHeartRateAndCalories,
            includeExerciseSets: includeExerciseSets,
            includeDescriptionSummary: includeSummary
        )
        let result = await model.uploadToStrava(workoutId: workout.id, options: options)
        guard let result else { errorMessage = "Could not start the upload. Pull to refresh and try again."; return }
        if result.state == "failed" {
            errorMessage = result.error
            if let unmapped = result.unmappedExercises { unmappedExerciseNames = unmapped }
            return
        }
        dismiss()
    }
}
