import CoreLocation
import MapKit
import SwiftUI

/// Two consecutive, unmerged recordings of the same activity type with a short gap between
/// them — the "your run was split in two" case from the redesign handoff (watch died,
/// accidental stop). Detected from real timestamps, not a stored flag.
struct SplitRunCandidate: Identifiable, Hashable {
    let first: Workout
    let second: Workout
    var id: String { first.id }

    /// Gap between the end of `first` and the start of `second`.
    var gapMinutes: Int {
        let end = first.startTime.addingTimeInterval((first.elapsedDurationMinutes ?? first.durationMinutes) * 60)
        return max(0, Int(second.startTime.timeIntervalSince(end) / 60))
    }

    static func == (lhs: SplitRunCandidate, rhs: SplitRunCandidate) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Scans time-sorted workouts for adjacent, same-type, unmerged pairs within a short gap.
    static func detect(in workouts: [Workout]) -> [SplitRunCandidate] {
        let sorted = workouts.sorted { $0.startTime < $1.startTime }
        var result: [SplitRunCandidate] = []
        for index in 0..<max(0, sorted.count - 1) {
            let a = sorted[index], b = sorted[index + 1]
            guard a.merge == nil, b.merge == nil, a.progressaDetails == nil, b.progressaDetails == nil,
                  a.typeCode == b.typeCode else { continue }
            let end = a.startTime.addingTimeInterval((a.elapsedDurationMinutes ?? a.durationMinutes) * 60)
            let gap = b.startTime.timeIntervalSince(end)
            if gap > 0, gap <= 15 * 60 { result.append(SplitRunCandidate(first: a, second: b)) }
        }
        return result
    }
}

/// One row in the log: either an ordinary workout card, or a connected split-run block
/// replacing the two workout cards it covers.
private enum LogItem: Identifiable {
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

struct WorkoutsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var uploadTarget: Workout?
    @State private var mergeCandidate: SplitRunCandidate?

    private var splitRunCandidates: [SplitRunCandidate] { SplitRunCandidate.detect(in: model.displayWorkouts) }
    private var hiddenWorkoutIds: Set<String> { Set(splitRunCandidates.flatMap { [$0.first.id, $0.second.id] }) }
    private var firstReadyUpload: Workout? {
        guard let item = model.stravaQueue.first(where: \.canUpload) else { return nil }
        return model.displayWorkouts.first { $0.id == item.id }
    }
    private var logItems: [LogItem] {
        let items: [LogItem] = model.displayWorkouts.filter { !hiddenWorkoutIds.contains($0.id) }.map { .workout($0) }
            + splitRunCandidates.map { .splitRun($0) }
        return items.sorted { $0.sortDate > $1.sortDate }
    }

    var body: some View {
        List {
            Section {
                StravaSummaryCard(
                    pendingCount: model.pendingStravaCount,
                    mergeCount: splitRunCandidates.count,
                    connected: model.stravaConnected,
                    isConnecting: model.isLoading,
                    onConnect: { Task { await model.connectStrava() } },
                    onUpload: { uploadTarget = firstReadyUpload },
                    canUpload: firstReadyUpload != nil
                )
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            if let candidate = splitRunCandidates.first {
                Section {
                    SplitRunBanner(candidate: candidate) { mergeCandidate = candidate }
                }
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }

            Section {
                ForEach(logItems) { item in
                    logRow(for: item)
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                }
                if model.isLoadingMoreWorkouts { QHLoadingState(label: "Loading older workouts…") }
            } header: {
                Text("This week")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }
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
                NavigationLink { StravaSyncCenterView() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .accessibilityLabel("Sync options")
            }
        }
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .sheet(item: $uploadTarget) { UploadToStravaView(workout: $0).environmentObject(model) }
        .sheet(item: $mergeCandidate) { candidate in
            MergeActivitiesView(first: candidate.first, second: candidate.second).environmentObject(model)
        }
        .task {
            await model.refreshStravaQueue()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                await model.checkProcessingStravaUploads()
            }
        }
        .refreshable { await model.refreshAll() }
    }

    @ViewBuilder
    private func logRow(for item: LogItem) -> some View {
        switch item {
        case .workout(let workout):
            let card = WorkoutLogCard(
                workout: workout,
                stravaItem: model.stravaQueue.first { $0.id == workout.id },
                stravaConnected: model.stravaConnected,
                onUpload: { uploadTarget = workout }
            )
            card.task {
                if workout.id == model.displayWorkouts.last?.id { await model.loadMoreWorkouts() }
            }
        case .splitRun(let candidate):
            SplitRunRow(candidate: candidate) { mergeCandidate = candidate }
        }
    }
}

/// The handoff's "Strava" card at the top of the log: upload shortcut + sync center entry,
/// or a connect prompt when Strava isn't linked yet.
private struct StravaSummaryCard: View {
    let pendingCount: Int
    let mergeCount: Int
    let connected: Bool
    let isConnecting: Bool
    var onConnect: () -> Void
    var onUpload: () -> Void
    var canUpload: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: QHSpacing.md) {
            HStack(spacing: QHSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(QHAccent.stravaTint)
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)).foregroundStyle(QHAccent.strava)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Strava").font(.system(size: 16, weight: .bold))
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if connected {
                HStack(spacing: QHSpacing.sm) {
                    QHBigButton(title: "Upload to Strava", systemImage: "arrow.up", background: QHAccent.strava) { onUpload() }
                        .frame(height: 44)
                        .disabled(!canUpload)
                        .opacity(canUpload ? 1 : 0.5)
                    NavigationLink { StravaSyncCenterView() } label: {
                        Text("Sync center")
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .background(QHSurface.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(.primary)
                    }
                }
            } else {
                QHBigButton(title: "Connect Strava", systemImage: "link", background: QHAccent.strava, isLoading: isConnecting, action: onConnect)
                    .frame(height: 44)
            }
        }
        .qhCard()
    }

    private var subtitle: String {
        guard connected else { return "Not connected" }
        var parts: [String] = []
        if pendingCount > 0 { parts.append("\(pendingCount) ready to upload") }
        if mergeCount > 0 { parts.append("\(mergeCount) split run\(mergeCount == 1 ? "" : "s") to merge") }
        return parts.isEmpty ? "Everything is up to date" : parts.joined(separator: " · ")
    }
}

/// "Your run was split in two" prompt above the log, matching Main.dc.html.
private struct SplitRunBanner: View {
    let candidate: SplitRunCandidate
    var onMerge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: QHSpacing.md) {
            HStack(alignment: .top, spacing: QHSpacing.md) {
                Image(systemName: "link").font(.system(size: 18, weight: .semibold)).foregroundStyle(QHAccent.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your run was split in two").font(.system(size: 15, weight: .bold))
                    Text("Two runs on \(candidate.first.startTime.formatted(.dateTime.day().month(.abbreviated))), only \(candidate.gapMinutes) min apart. Stick them together into one activity.")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            QHBigButton(title: "Merge activities", background: QHAccent.primary) { onMerge() }
                .frame(height: 44)
        }
        .padding(QHSpacing.lg)
        .background(QHAccent.primaryTint, in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
    }
}

/// The connected part 1 / gap / part 2 block replacing two ordinary cards for a detected
/// split run, matching Main.dc.html's timeline block.
private struct SplitRunRow: View {
    let candidate: SplitRunCandidate
    var onMerge: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            partRow(candidate.first, label: "part 1")
            HStack(spacing: QHSpacing.sm) {
                Rectangle().fill(QHAccent.primary).frame(width: 2, height: 24)
                    .padding(.leading, 12)
                Text("\(candidate.gapMinutes) min gap · watch stopped")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(QHAccent.primaryTextOnTint)
                Spacer(minLength: 0)
                QHInlineActionButton(title: "Merge", background: QHAccent.primary, foreground: .white, action: onMerge)
            }
            .padding(.vertical, QHSpacing.sm).padding(.horizontal, QHSpacing.lg)
            .background(Color(uiColor: .systemBackground))
            partRow(candidate.second, label: "part 2")
        }
        .clipShape(RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
    }

    private func partRow(_ workout: Workout, label: String) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(workout.startTime.formatted(date: .omitted, time: .shortened)) · \(workout.sourceName ?? workout.source)")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                Text("Running · \(label)").font(.system(size: 18, weight: .bold))
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if workout.distanceAvailable != false, workout.distanceMeters > 0 {
                    Text("\((workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(1)))) km")
                        .font(.system(size: 18, weight: .bold))
                }
                Text("\(Int(workout.effectiveDurationMinutes)) min").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(QHSpacing.lg)
        .background(Color(uiColor: .systemBackground))
    }
}

/// One workout card: tappable top content (date/title/metrics) plus a non-tappable Strava
/// status row with its own action, matching the redesign's fixed card structure.
private struct WorkoutLogCard: View {
    let workout: Workout
    let stravaItem: StravaQueueItem?
    let stravaConnected: Bool
    var onUpload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: QHSpacing.md) {
            NavigationLink(value: workout) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text([workout.startTime.formatted(date: .abbreviated, time: .shortened), workout.sourceName].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        if workout.progressaDetails != nil {
                            Text("PROGRESSA")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(QHAccent.progressa)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(QHAccent.progressaTint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                    Text(workout.title).font(.system(size: 20, weight: .bold)).lineLimit(2)
                    HStack(alignment: .firstTextBaseline, spacing: QHSpacing.xl) {
                        ForEach(Self.metrics(for: workout)) { metric in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(metric.value).font(.qhValue(20))
                                Text(metric.label).font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if stravaConnected {
                Divider()
                HStack {
                    statusLabel
                    Spacer(minLength: 8)
                    actionButton
                }
            }
        }
        .qhCard()
    }

    @ViewBuilder private var statusLabel: some View {
        switch stravaItem?.state {
        case "ready", "existing":
            QHStatusLabel(text: "On Strava", color: QHAccent.success, style: .check)
        case "failed":
            QHStatusLabel(text: "Upload failed", color: QHAccent.strava)
        case "processing", "uncertain":
            QHStatusLabel(text: "Checking Strava…", color: .secondary)
        case "blocked":
            QHStatusLabel(text: stravaItem?.error ?? "Needs review", color: .secondary)
        default:
            QHStatusLabel(text: "Not on Strava", color: QHAccent.strava)
        }
    }

    @ViewBuilder private var actionButton: some View {
        if let stravaItem, stravaItem.canUpload || stravaItem.canCheck {
            QHInlineActionButton(
                title: stravaItem.canCheck ? "Check status" : (stravaItem.state == "failed" ? "Retry" : "Upload"),
                background: QHAccent.stravaTint, foreground: QHAccent.stravaTextOnTint,
                action: onUpload
            )
        } else if stravaItem == nil {
            QHInlineActionButton(title: "Upload", background: QHAccent.stravaTint, foreground: QHAccent.stravaTextOnTint, action: onUpload)
        }
    }

    static func metrics(for workout: Workout) -> [QHWorkoutMetric] {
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
        } else if let details = workout.progressaDetails {
            items.append(QHWorkoutMetric(label: "Exercises · sets", value: "\(details.exerciseCount) · \(details.totalSets)"))
            items.append(QHWorkoutMetric(label: "kcal", value: "\(Int(workout.effectiveEnergyKcal))"))
        } else if workout.energyAvailable != false {
            items.append(QHWorkoutMetric(label: "Energy", value: "\(Int(workout.effectiveEnergyKcal)) kcal"))
        }
        return items
    }
}

struct WorkoutDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var routeCoordinates: [CLLocationCoordinate2D] = []
    @State private var undoing = false
    @State private var undoConfirmation = false
    @State private var mergeError: String?
    @State private var uploading = false
    @State private var merging = false
    let workout: Workout

    private var stravaItem: StravaQueueItem? { model.stravaQueue.first { $0.id == workout.id } }
    private var unmappedExercises: [String] { stravaItem?.unmappedExercises ?? [] }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                statsGrid
                if routeCoordinates.count >= 2 {
                    RouteMapView(coordinates: routeCoordinates)
                        .frame(height: 200).clipShape(RoundedRectangle(cornerRadius: 16))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Recorded workout route")
                        .accessibilityIdentifier("workoutRoute")
                }
                whereThisWorkoutLives
                if let note = workout.metricsNote, !note.isEmpty {
                    Text(note).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                sourcesCard
                if let details = workout.progressaDetails { exercisesCard(details) }
            }
            .padding()
            .padding(.bottom, 120)
        }
        .background(QHSurface.background).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            QHStickyBar {
                QHBigButton(title: "Upload to Strava", systemImage: "arrow.up", background: QHAccent.strava, isLoading: uploading) {
                    Task {
                        uploading = true; defer { uploading = false }
                        await model.uploadStravaWorkouts(ids: [workout.id])
                    }
                }
                QHBigButton(title: "Merge with previous or next activity", systemImage: "link", background: QHAccent.primaryTint, foreground: QHAccent.primaryTextOnTint) {
                    merging = true
                }
            }
        }
        .sheet(isPresented: $merging) { MergeActivitiesView(first: workout, second: nil).environmentObject(model) }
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(workout.startTime.formatted(date: .complete, time: .shortened)) · \(workout.sourceName ?? workout.source)")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            Text(workout.progressaDetails != nil ? "Strength training" : workout.typeCode == 3 ? "Cycling" : workout.title)
                .font(.system(size: 30, weight: .heavy))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: QHSpacing.lg) {
            statItem("Duration", "\(Int(workout.effectiveDurationMinutes)) min")
            if workout.energyAvailable != false { statItem("Energy", "\(Int(workout.effectiveEnergyKcal)) kcal") }
            if workout.averageHeartRate > 0 { statItem("Avg heart rate", "\(Int(workout.averageHeartRate)) bpm") }
            if workout.maxHeartRate > 0 { statItem("Max heart rate", "\(Int(workout.maxHeartRate)) bpm") }
            if workout.distanceAvailable != false, workout.distanceMeters > 0 {
                statItem("Distance", "\((workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(2)))) km")
            }
            if workout.elevationGainMeters > 0 { statItem("Elevation gain", "\(Int(workout.elevationGainMeters)) m") }
        }
        .padding(18)
        .qhCard()
    }

    private func statItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
            Text(value).font(.qhValue(24, weight: .bold))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var whereThisWorkoutLives: some View {
        VStack(alignment: .leading, spacing: QHSpacing.md) {
            Text("Where this workout lives")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            livesRow(icon: "heart.fill", iconColor: QHDomain.heart.color, iconTint: QHDomain.heart.color.opacity(0.14), title: "Apple Health",
                     status: workout.source == "healthkit" ? "Source" : (workout.healthActivityLink != nil ? "Linked" : "Not linked"),
                     statusColor: workout.source == "healthkit" || workout.healthActivityLink != nil ? QHAccent.success : .secondary)
            if let details = workout.progressaDetails {
                livesRow(icon: "figure.strengthtraining.traditional", iconColor: QHAccent.progressa, iconTint: QHAccent.progressaTint, title: "Progressa",
                         status: "Linked · \(details.exerciseCount) exercises", statusColor: QHAccent.success)
            }
            livesRow(icon: "arrow.up", iconColor: QHAccent.strava, iconTint: QHAccent.stravaTint, title: "Strava",
                     status: stravaStatusText, statusColor: stravaItem?.state == "ready" || stravaItem?.state == "existing" ? QHAccent.success : QHAccent.stravaTextOnTint)
            if !unmappedExercises.isEmpty {
                Text("\(unmappedExercises.count) exercise\(unmappedExercises.count == 1 ? "" : "s") need\(unmappedExercises.count == 1 ? "s" : "") a Strava name before sets can be included. You can fix it in the upload screen.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(uiColor: .systemOrange))
                    .padding(10)
                    .background(QHAccent.stravaTint.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .qhCard()
    }

    private var stravaStatusText: String {
        switch stravaItem?.state {
        case "ready", "existing": return "On Strava"
        case "processing", "uncertain": return "Checking…"
        case "failed": return "Upload failed"
        case "blocked": return "Needs review"
        default: return "Not uploaded"
        }
    }

    private func livesRow(icon: String, iconColor: Color, iconTint: Color, title: String, status: String, statusColor: Color) -> some View {
        HStack(spacing: QHSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(iconTint)
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(iconColor)
            }.frame(width: 36, height: 36)
            Text(title).font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 8)
            Text(status).font(.system(size: 13, weight: .semibold)).foregroundStyle(statusColor)
        }
    }

    private var sourcesCard: some View {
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
    }

    private func exercisesCard(_ details: ProgressaDetails) -> some View {
        QHCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Exercises").font(.system(size: 17, weight: .bold))
                    Spacer()
                    Text("\(details.exerciseCount) exercises · \(details.totalSets) sets").font(.system(size: 13)).foregroundStyle(.secondary)
                }
                if details.exercises.isEmpty {
                    Text("This cached workout has no exercise details yet. Sync Progressa again.")
                } else {
                    ForEach(details.exercises.prefix(3)) { exercise in
                        HStack {
                            Text(exercise.name).font(.system(size: 15))
                            Spacer()
                            Text("\(exercise.sets.count) sets").foregroundStyle(.secondary)
                        }
                    }
                    if details.exercises.count > 3 {
                        DisclosureGroup("Show all \(details.exercises.count)") {
                            ForEach(details.exercises.dropFirst(3)) { exercise in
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
                        }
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

    private func setLabel(_ set: ProgressaSet) -> String {
        var parts: [String] = []
        if let base = set.baseWeightKg, base > 0, let added = set.addedWeightKg { parts.append("Base \(base.formatted()) + added \(added.formatted()) kg") }
        if let weight = set.totalWeightKg ?? set.weightKg { parts.append("\(weight.formatted(.number.precision(.fractionLength(0...1)))) kg") }
        if let reps = set.reps { parts.append("× \(reps)") }
        if let rir = set.rir { parts.append("RIR \(rir.formatted(.number.precision(.fractionLength(0...1))))") }
        if let side = set.side, !side.isEmpty { parts.append(side.capitalized) }
        return parts.isEmpty ? "Recorded" : parts.joined(separator: " · ")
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
