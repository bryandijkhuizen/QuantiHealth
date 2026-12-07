import SwiftUI

/// Training side of the app: Progressa's workouts/routines, unified via the shared
/// database (see docs/progressa-integration.md §2.4/§7). Mirrors MainTabView's structure
/// but scoped to strength-training content and built on the same QH design-system
/// components (QHDomain.training, QHMetricCard, QHWorkoutCard, QHStatGrid, QHEmptyState).
struct TrainingTabView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView {
            NavigationStack { TrainingTodayView() }.tabItem { Label("Today", systemImage: "dumbbell.fill") }
            NavigationStack { TrainingLogView() }.tabItem { Label("Log", systemImage: "list.bullet.clipboard") }
            NavigationStack { if let id = model.indexAccountID { StrengthIndexView(accountID: id).id(id) } }.tabItem { Label("Progress Index", systemImage: "chart.line.uptrend.xyaxis") }
            NavigationStack { SettingsView() }.tabItem { Label("You", systemImage: "person.crop.circle") }
        }
    }
}

/// Training's "Today" screen: a summary of recent strength-training activity, or a
/// prompt to link Progressa if it isn't connected yet (required before unified
/// Training content is shown — see docs/progressa-integration.md §0 identity decision).
private struct TrainingTodayView: View {
    @EnvironmentObject private var model: AppModel

    private var trainingWorkouts: [Workout] {
        model.displayWorkouts.filter { $0.progressaDetails != nil || $0.isProgressa }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.progressaConnected {
                    ProgressaLinkPrompt()
                } else if let latest = trainingWorkouts.first {
                    QHStatGrid {
                        QHMetricCard(domain: .training, label: "This week", value: "\(weekCount)", unit: "workouts")
                        QHMetricCard(domain: .training, icon: "scalemass.fill", label: "Volume", value: volumeLabel(latest), unit: "kg")
                    }
                    NavigationLink(value: latest) {
                        QHWorkoutCard(
                            title: latest.title,
                            dateText: latest.startTime.formatted(date: .abbreviated, time: .shortened),
                            deviceText: latest.sourceName,
                            metrics: trainingMetrics(latest),
                            badge: "PROGRESSA LINKED",
                            badgeColor: QHDomain.training.color
                        )
                    }.buttonStyle(.plain)
                } else {
                    QHEmptyState(
                        systemImage: "dumbbell.fill",
                        title: "No workouts yet",
                        message: "Log a workout in Progressa to see it here."
                    )
                }
            }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 18)
        }
        .navigationTitle("Training")
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .refreshable { await model.refreshAll() }
        .background(QHSurface.background.ignoresSafeArea())
    }

    private var weekCount: Int {
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        return trainingWorkouts.filter { $0.startTime >= weekAgo }.count
    }

    private func volumeLabel(_ workout: Workout) -> String {
        guard let details = workout.progressaDetails, details.hasVolumeData else { return "No data" }
        return Int(details.totalVolumeKg).formatted(.number.precision(.fractionLength(0)))
    }

    private func trainingMetrics(_ workout: Workout) -> [QHWorkoutMetric] {
        var items: [QHWorkoutMetric] = [QHWorkoutMetric(label: "Duration", value: "\(Int(workout.effectiveDurationMinutes)) min")]
        if let details = workout.progressaDetails {
            items.append(QHWorkoutMetric(label: "Exercises", value: "\(details.exerciseCount)"))
            items.append(QHWorkoutMetric(label: "Sets", value: "\(details.totalSets)"))
        }
        return items
    }
}

/// Training's workout log: the same list/card pattern as WorkoutsView, filtered to
/// Progressa-sourced workouts.
private struct TrainingLogView: View {
    @EnvironmentObject private var model: AppModel

    private var trainingWorkouts: [Workout] {
        model.displayWorkouts.filter { $0.progressaDetails != nil || $0.isProgressa }
    }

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
            ForEach(trainingWorkouts) { workout in
                NavigationLink(value: workout) {
                    QHWorkoutCard(
                        title: workout.title,
                        dateText: workout.startTime.formatted(date: .abbreviated, time: .shortened),
                        deviceText: workout.sourceName,
                        metrics: [
                            QHWorkoutMetric(label: "Duration", value: "\(Int(workout.effectiveDurationMinutes)) min"),
                        ] + (workout.progressaDetails.map { [QHWorkoutMetric(label: "Sets", value: "\($0.totalSets)")] } ?? []),
                        badge: "PROGRESSA LINKED",
                        badgeColor: QHDomain.training.color
                    )
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
        }
        .scrollContentBackground(.hidden)
        .background(QHSurface.background)
        .overlay {
            if !model.progressaConnected {
                ProgressaLinkPrompt()
            } else if trainingWorkouts.isEmpty {
                QHEmptyState(
                    systemImage: "dumbbell.fill",
                    title: "No workouts",
                    message: "Log a workout in Progressa to see it here."
                )
            }
        }
        .navigationTitle("Workout log")
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .refreshable { await model.refreshAll() }
    }
}

/// Shown wherever Training content requires Progressa to be linked first — the
/// unified strength-training experience only applies once linked (identity option (a),
/// docs/progressa-integration.md §0), so there is no shadow data to show before that.
private struct ProgressaLinkPrompt: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        QHCard {
            VStack(alignment: .leading, spacing: QHSpacing.md) {
                QHSectionHeader(title: "Link Progressa", systemImage: "dumbbell.fill", domain: .training)
                Text("Connect your Progressa account to bring your strength-training workouts into Quantivita.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button { Task { await model.connectProgressa() } } label: {
                    if model.isLoading { ProgressView().frame(maxWidth: .infinity) }
                    else { Text("Connect Progressa").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isLoading)
            }
        }
        .padding(.horizontal, 18).padding(.top, 8)
    }
}
