import CoreLocation
import MapKit
import SwiftUI

struct WorkoutsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingStravaQueue = false

    var body: some View {
        List {
            if model.progressaConnected {
                Button { Task { await model.syncProgressa() } } label: {
                    if model.isSyncingProgressa {
                        HStack { ProgressView(); Text("Syncing Progressa…") }
                    } else {
                        Label("Sync Progressa", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(model.isSyncingProgressa)
            }
            Button { Task { await model.forceSyncAllWorkouts() } } label: {
                Label("Force sync all workouts", systemImage: "arrow.triangle.2.circlepath.circle")
            }
            .disabled(model.isLoading)
            ForEach(model.displayWorkouts) { workout in
                NavigationLink(value: workout) {
                    QHWorkoutCard(
                        title: workout.title,
                        dateText: workout.startTime.formatted(date: .abbreviated, time: .shortened),
                        deviceText: workout.sourceName,
                        metrics: workoutRowMetrics(workout),
                        badge: workout.progressaDetails != nil ? "PROGRESSA LINKED" : nil,
                        badgeColor: .purple
                    )
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .task {
                    if workout.id == model.displayWorkouts.last?.id { await model.loadMoreWorkouts() }
                }
            }
            if model.isLoadingMoreWorkouts { QHLoadingState(label: "Loading older workouts…") }
        }
        .scrollContentBackground(.hidden)
        .background(QHSurface.background)
        .overlay {
            if model.displayWorkouts.isEmpty {
                QHEmptyState(
                    systemImage: "figure.run",
                    title: "No workouts",
                    message: "Connect Apple Health or Progressa to load workout history."
                )
            }
        }
        .navigationTitle("Workout log")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showingStravaQueue = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.circle")
                        if model.pendingStravaCount > 0 {
                            Text(model.pendingStravaCount.formatted())
                                .font(.caption.bold()).monospacedDigit()
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.tint, in: Capsule()).foregroundStyle(.white)
                        }
                    }
                }
                .accessibilityLabel("Strava uploads, \(model.pendingStravaCount) pending")
            }
            ToolbarItem(placement: .primaryAction) {
                NavigationLink { MergeLabView() } label: { Label("Combine", systemImage: "square.stack.3d.up") }
            }
        }
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .sheet(isPresented: $showingStravaQueue) { StravaUploadQueueView().environmentObject(model) }
        .task {
            await model.refreshStravaQueue()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                await model.checkProcessingStravaUploads()
            }
        }
        .refreshable { await model.refreshAll() }
    }

    private func workoutRowMetrics(_ workout: Workout) -> [QHWorkoutMetric] {
        let hasDistance = workout.distanceAvailable != false && workout.distanceMeters > 0
        var items: [QHWorkoutMetric] = []
        if hasDistance {
            let km = workout.distanceMeters / 1000
            items.append(QHWorkoutMetric(label: "Distance", value: "\(km.formatted(.number.precision(.fractionLength(1)))) km"))
        }
        items.append(QHWorkoutMetric(label: "Time", value: "\(Int(workout.effectiveDurationMinutes)) min"))
        if hasDistance, workout.effectiveDurationMinutes > 0 {
            let paceMinPerKm = workout.effectiveDurationMinutes / (workout.distanceMeters / 1000)
            let mins = Int(paceMinPerKm)
            let secs = Int((paceMinPerKm - Double(mins)) * 60)
            items.append(QHWorkoutMetric(label: "Pace", value: String(format: "%d:%02d /km", mins, secs)))
        } else if workout.energyAvailable != false {
            items.append(QHWorkoutMetric(label: "Energy", value: "\(Int(workout.effectiveEnergyKcal)) kcal"))
        }
        return items
    }
}

private struct StravaUploadQueueView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var mappingItem: StravaQueueItem?

    var body: some View {
        NavigationStack {
            List {
                if !model.stravaConnected {
                    Section {
                        Text("Connect Strava to check existing activities and upload completed workouts.")
                        Button("Connect Strava") { Task { await model.connectStrava() } }
                    }
                } else {
                    Section {
                        if model.isLoadingStravaQueue { ProgressView("Checking Strava…") }
                        if let error = model.stravaQueueError {
                            Text(error).font(.footnote).foregroundStyle(.secondary)
                            Button("Retry check") { Task { await model.refreshStravaQueue() } }
                        }
                        Button {
                            Task { await model.uploadStravaWorkouts(ids: model.stravaQueue.filter(\.canUpload).map(\.id)) }
                        } label: {
                            Label("Upload all", systemImage: "arrow.up.circle.fill")
                        }
                        .disabled(model.isUploadingStrava || model.isLoadingStravaQueue || !model.stravaQueue.contains(where: \.canUpload))
                        if model.stravaQueue.isEmpty && !model.isLoadingStravaQueue && model.stravaQueueError == nil {
                            Text("No pending workouts").foregroundStyle(.secondary)
                        }
                    } footer: {
                        Text("Existing Strava activities stay unchanged. Exercise sets can only be included in new uploads.")
                    }
                    ForEach(model.stravaQueue) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.title).font(.headline)
                            if let date = item.startDate {
                                Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                            }
                            HStack {
                                if item.state == "uploading" || item.state == "processing" { ProgressView() }
                                else if !item.isPending { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                Text(item.statusLabel).font(.subheadline)
                            }
                            if let error = item.error { Text(error).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                            if !(item.unmappedExercises ?? []).isEmpty {
                                Button("Map exercises") { mappingItem = item }
                                    .buttonStyle(.bordered)
                                    .disabled(model.isUploadingStrava || model.isLoadingStravaQueue)
                            } else if item.canUpload || item.canCheck {
                                Button(item.canCheck ? "Check status" : item.state == "failed" ? "Retry upload" : "Upload") {
                                    Task { await model.uploadStravaWorkouts(ids: [item.id]) }
                                }
                                .buttonStyle(.bordered)
                                .disabled(model.isUploadingStrava || model.isLoadingStravaQueue)
                            }
                        }.padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Strava uploads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .refreshable { await model.refreshStravaQueue() }
            .task { await model.refreshStravaQueue() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(item: $mappingItem) { item in
            StravaExerciseMappingView(workoutId: item.id, names: item.unmappedExercises ?? [])
                .environmentObject(model)
        }
    }
}

/// Lets the user resolve a Strava upload that failed because it logged an exercise Strava's
/// fixed strength vocabulary doesn't recognize (see strava-sync.js's exerciseType/aliases).
/// The chosen mapping is saved per-account, so it covers every future workout with that name.
private struct StravaExerciseMappingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let workoutId: String
    let names: [String]

    @State private var choices: [String: String] = [:]
    @State private var saving = false
    @State private var error: String?

    private var allChosen: Bool { names.allSatisfy { choices[$0] != nil } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Strava only accepts exercises from its own fixed list. Pick the closest match for each name below; Quantivita will remember it for next time.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(names, id: \.self) { name in
                    NavigationLink {
                        StravaExerciseTypePicker(selected: choices[name]) { choices[name] = $0 }
                    } label: {
                        HStack {
                            Text(name)
                            Spacer()
                            Text(choices[name]?.replacingOccurrences(of: "_", with: " ").capitalized ?? "Choose…")
                                .foregroundStyle(choices[name] == nil ? .secondary : .primary)
                        }
                    }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .navigationTitle("Map exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await saveAndRetry() }
                    } label: {
                        if saving { ProgressView() } else { Text("Save & retry") }
                    }
                    .disabled(!allChosen || saving)
                }
            }
            .task { await model.loadStravaExerciseTypesIfNeeded() }
        }
    }

    private func saveAndRetry() async {
        saving = true
        defer { saving = false }
        do {
            for (name, stravaType) in choices { try await model.mapStravaExercise(name: name, to: stravaType) }
            dismiss()
            await model.uploadStravaWorkouts(ids: [workoutId])
        } catch { self.error = error.localizedDescription }
    }
}

private struct StravaExerciseTypePicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let selected: String?
    var onPick: (String) -> Void

    @State private var query = ""
    private var results: [String] {
        guard !query.isEmpty else { return model.stravaExerciseTypes }
        return model.stravaExerciseTypes.filter { $0.localizedCaseInsensitiveContains(query.replacingOccurrences(of: " ", with: "_")) }
    }

    var body: some View {
        List(results, id: \.self) { type in
            Button {
                onPick(type)
                dismiss()
            } label: {
                HStack {
                    Text(type.replacingOccurrences(of: "_", with: " ").capitalized)
                    Spacer()
                    if type == selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("Choose exercise")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MergeLabView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: [String] = []
    @State private var preview: WorkoutMergePreview?
    @State private var strategy = "concatenate"
    @State private var busy = false
    @State private var error: String?
    @State private var confirming = false

    private var workouts: [Workout] { model.displayWorkouts.filter { $0.merge == nil && $0.progressaDetails == nil } }
    var body: some View {
        List {
            Section {
                Text("Combine parts of one training inside Quantivita. Original activities stay unchanged in Apple Health and Strava.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Select activities") {
                if preview != nil {
                    Button("Change selection") { preview = nil; strategy = "concatenate" }
                }
                ForEach(preview == nil ? workouts : workouts.filter { selected.contains($0.id) }) { workout in
                    Button {
                        if selected.contains(workout.id) { selected.removeAll { $0 == workout.id } }
                        else { selected.append(workout.id) }
                        preview = nil; strategy = "concatenate"
                    } label: {
                        HStack(alignment: .top) {
                            Image(systemName: selected.contains(workout.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(workout.title).foregroundStyle(.primary)
                                Text(workout.startTime.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                                Text("\(Int(workout.durationMinutes)) min · \(workout.sourceName ?? workout.source)")
                                Text("Ends \((workout.startTime.addingTimeInterval((workout.elapsedDurationMinutes ?? workout.durationMinutes) * 60)).formatted(date: .abbreviated, time: .shortened))")
                                if selected.first == workout.id { Text("First selected source").foregroundStyle(.tint) }
                            }.font(.subheadline)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected.contains(workout.id) ? .isSelected : [])
                }
            }.disabled(busy)
            if let preview {
                Section("Preview") {
                    LabeledContent("Activities", value: "\(preview.sources.count)")
                    LabeledContent("Active duration", value: "\(Int(preview.workout.durationMinutes)) min")
                    if let elapsed = preview.workout.elapsedDurationMinutes { LabeledContent("Elapsed duration", value: "\(Int(elapsed)) min") }
                    if preview.workout.distanceAvailable != false, preview.workout.distanceMeters > 0 {
                        LabeledContent("Distance", value: "\((preview.workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(1)))) km")
                    }
                    if preview.workout.energyAvailable != false { LabeledContent("Energy", value: "\(Int(preview.workout.energyKcal)) kcal") }
                    if preview.overlapSeconds > 1 { LabeledContent("Overlap", value: "\(Int(preview.overlapSeconds / 60)) min") }
                    ForEach(preview.warnings, id: \.self) { Text($0).foregroundStyle(.orange) }
                    if let note = preview.workout.metricsNote { Text(note).font(.footnote).foregroundStyle(.secondary) }
                }
                if preview.overlapSeconds > 1 {
                    Section("Handle overlap") {
                        Button("Keep measurements from first selected source") { strategy = "duplicate"; Task { await loadPreview() } }
                        Button("Combine time; leave distance and energy unknown") { strategy = "time_only"; Task { await loadPreview() } }
                    }.disabled(busy)
                }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle("Combine activities")
        .safeAreaInset(edge: .bottom) {
            Button {
                if preview?.canMerge == true { confirming = true }
                else { Task { await loadPreview() } }
            } label: {
                HStack { if busy { ProgressView() }; Text(preview?.canMerge == true ? "Confirm combination" : "Preview combination") }
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(selected.count < 2 || busy || (preview != nil && preview?.canMerge == false))
            .padding().background(.bar)
        }
        .confirmationDialog("Combine these activities?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Combine in Quantivita") {
                Task {
                    busy = true; defer { busy = false }
                    do { try await model.confirmWorkoutMerge(ids: selected, strategy: strategy); dismiss() }
                    catch { self.error = error.localizedDescription }
                }
            }
        } message: { Text("You can undo this from the combined activity. Source activities remain unchanged.") }
    }
    private func loadPreview() async {
        busy = true; error = nil; preview = nil
        defer { busy = false }
        do { preview = try await model.previewWorkoutMerge(ids: selected, strategy: strategy) }
        catch { self.error = error.localizedDescription }
    }
}

struct WorkoutDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var routeCoordinates: [CLLocationCoordinate2D] = []
    @State private var undoing = false
    @State private var undoConfirmation = false
    @State private var mergeError: String?
    let workout: Workout

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Label {
                            Text(workout.progressaDetails != nil ? "Strength training" : workout.typeCode == 3 ? "Cycling" : "Workout")
                        } icon: {
                            Image(systemName: workout.progressaDetails != nil ? "dumbbell.fill" : workout.typeCode == 3 ? "figure.indoor.cycle" : "figure.run")
                                .foregroundStyle(QHDomain.workouts.color)
                        }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Text(workout.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                        Text(workout.startTime.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)

                    Text(workout.distanceAvailable != false && workout.distanceMeters > 0
                         ? "\((workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(2)))) km"
                         : "\(Int(workout.effectiveDurationMinutes)) min")
                        .font(.qhValue(headlineSize, weight: .bold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if routeCoordinates.count >= 2 {
                        RouteMapView(coordinates: routeCoordinates)
                            .frame(height: 200).clipShape(RoundedRectangle(cornerRadius: 16))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Recorded workout route")
                            .accessibilityIdentifier("workoutRoute")
                    }
                    Divider()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: metricWidth), alignment: .leading)], spacing: 12) {
                        metric("Duration", value: workout.effectiveDurationMinutes, unit: "min", symbol: "clock", domain: .workouts)
                        if workout.energyAvailable != false {
                            metric("Energy", value: workout.effectiveEnergyKcal, unit: "kcal", symbol: "flame", domain: .energy)
                        }
                        if workout.elevationGainMeters > 0 {
                            metric("Elevation gain", value: workout.elevationGainMeters, unit: "m", symbol: "mountain.2", domain: .workouts)
                        }
                        if workout.averageHeartRate > 0 {
                            metric("Average heart rate", value: workout.averageHeartRate, unit: "bpm", symbol: "heart", domain: .heart)
                        }
                        if workout.maxHeartRate > 0 {
                            metric("Maximum heart rate", value: workout.maxHeartRate, unit: "bpm", symbol: "heart.fill", domain: .heart)
                        }
                        if let value = workout.avgPowerWatts { metric("Average power", value: value, unit: "W", symbol: "bolt", domain: .workouts) }
                        if let value = workout.maxPowerWatts { metric("Maximum power", value: value, unit: "W", symbol: "bolt.fill", domain: .workouts) }
                        if let value = workout.normalizedPowerWatts { metric("Normalized power", value: value, unit: "W", symbol: "waveform.path", domain: .workouts) }
                        if let value = workout.avgCadenceRpm { metric("Average cadence", value: value, unit: "rpm", symbol: "arrow.triangle.2.circlepath", domain: .workouts) }
                        if let value = workout.maxCadenceRpm { metric("Maximum cadence", value: value, unit: "rpm", symbol: "arrow.triangle.2.circlepath", domain: .workouts) }
                        if let elapsed = workout.elapsedDurationMinutes, elapsed > workout.effectiveDurationMinutes + 1 {
                            metric("Elapsed duration", value: elapsed, unit: "min", symbol: "stopwatch", domain: .workouts)
                        }
                    }
                }
                .padding(20)
                .background(QHSurface.card, in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous).strokeBorder(QHSurface.border, lineWidth: 1)
                }
                if let note = workout.metricsNote, !note.isEmpty {
                    Text(note).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                QHCard {
                    VStack(alignment: .leading, spacing: 10) {
                        DisclosureGroup("Sources") {
                            if let sources = workout.merge?.sources ?? workout.duplicateSources {
                                ForEach(sources) { source in
                                    VStack(alignment: .leading) {
                                        Text(source.title ?? "Workout").font(.subheadline.bold())
                                        Text([source.sourceName ?? source.provider, source.importedVia].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption)
                                        if let start = source.startTime { Text(start).font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            } else { Text("\(workout.sourceName ?? workout.source) · \(workout.importedVia ?? workout.source)") }
                        }
                        if let merge = workout.merge {
                            Text("Combined \(merge.createdAt)").font(.caption).foregroundStyle(.secondary)
                            ForEach(merge.warnings, id: \.self) { Text($0).font(.footnote).foregroundStyle(.orange) }
                            Button(undoing ? "Undoing…" : "Undo combination") { undoConfirmation = true }.disabled(undoing)
                        }
                        if let mergeError { Text(mergeError).foregroundStyle(.red) }
                    }
                }
                if let details = workout.progressaDetails {
                    QHCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(workout.progressaWorkoutTitle ?? "Progressa workout").font(.title2.bold())
                            Text("Linked Progressa details").font(.caption).foregroundStyle(.purple)
                            Text("Exercises").font(.title2.bold())
                            Text("\(details.exerciseCount) exercises · \(details.totalSets) sets")
                                .foregroundStyle(.secondary)
                            if details.exercises.isEmpty {
                                Text("This cached workout has no exercise details yet. Sync Progressa again.").padding(.top, 8)
                            }
                            ForEach(details.exercises) { exercise in
                                Divider().padding(.vertical, 6)
                                Text(exercise.name).font(.headline)
                                if let group = exercise.muscleGroup, !group.isEmpty { Text(group).font(.caption).foregroundStyle(.secondary) }
                                ForEach(Array(exercise.sets.enumerated()), id: \.offset) { index, set in
                                    HStack {
                                        Text("Set \(index + 1)")
                                        if set.isWarmup == true { Text("WARM-UP").font(.caption2.bold()).foregroundStyle(.orange) }
                                        Spacer()
                                        Text(setLabel(set)).monospacedDigit()
                                    }.font(.subheadline).padding(.top, 3)
                                }
                            }
                            if let id = workout.externalWorkoutId,
                               let url = URL(string: "progressa:///workout/\(id)") {
                                Link("Open full workout in Progressa", destination: url)
                                    .buttonStyle(.bordered).padding(.top, 10)
                            }
                        }
                    }
                }
            }.padding()
        }.background(QHSurface.background).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Undo this combination?", isPresented: $undoConfirmation, titleVisibility: .visible) {
            Button("Undo combination") {
                guard let merge = workout.merge else { return }
                Task {
                    undoing = true
                    defer { undoing = false }
                    do { try await model.undoWorkoutMerge(id: merge.id); dismiss() }
                    catch { mergeError = error.localizedDescription }
                }
            }
        } message: { Text("The original activities will appear separately in your log again.") }
        .task(id: workout.id) {
            routeCoordinates = await model.mergedRouteCoordinates(ids: Set(workout.merge?.sourceWorkoutIds ?? [workout.id]))
        }
    }

    private func setLabel(_ set: ProgressaSet) -> String {
        var parts: [String] = []
        if let base = set.baseWeightKg, base > 0, let added = set.addedWeightKg { parts.append("Base \(base.formatted()) + added \(added.formatted()) kg") }
        if let weight = set.totalWeightKg ?? set.weightKg { parts.append("\(weight.formatted(.number.precision(.fractionLength(0...1)))) kg") }
        if let reps = set.reps { parts.append("× \(reps)") }
        if let rir = set.rir { parts.append("RIR \(rir.formatted(.number.precision(.fractionLength(0...1))))") }
        if let side = set.side, !side.isEmpty { parts.append(side.capitalized) }
        return parts.isEmpty ? "Recorded" : parts.joined(separator: " · ")
    }
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var metricWidth: CGFloat = 130

    private func metric(_ title: String, value: Double, unit: String, symbol: String, domain: QHDomain, decimals: Int = 0) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(title).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: symbol).foregroundStyle(domain.color)
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            Text("\(value.formatted(.number.precision(.fractionLength(decimals)))) \(unit)")
                .font(.qhValue(20))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("\(title), \(value.formatted(.number.precision(.fractionLength(decimals)))) \(unit)")
    }

}

/// Non-interactive map that draws the combined GPS route as a polyline.
/// Uses MKMapView so it works on the iOS 16 deployment target.
struct RouteMapView: UIViewRepresentable {
    let coordinates: [CLLocationCoordinate2D]

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isUserInteractionEnabled = false
        map.pointOfInterestFilter = .excludingAll
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.removeOverlays(map.overlays)
        guard coordinates.count >= 2 else { return }
        let polyline = MKPolyline(coordinates: coordinates, count: coordinates.count)
        map.addOverlay(polyline)
        map.setVisibleMapRect(
            polyline.boundingMapRect,
            edgePadding: UIEdgeInsets(top: 24, left: 24, bottom: 24, right: 24),
            animated: false
        )
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, MKMapViewDelegate {
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.strokeColor = .systemOrange
            renderer.lineWidth = 4
            return renderer
        }
    }
}
