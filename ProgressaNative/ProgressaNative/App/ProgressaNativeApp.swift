import SwiftUI

@main
struct ProgressaNativeApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = ProgressaModel()
    @AppStorage("progressa.theme") private var theme = ProgressaThemeMode.system.rawValue
    @AppStorage("progressa.accent") private var accent = ProgressaAccent.presets[0].id

    init() {
        PGAppearance.apply(accent: ProgressaAccent.preset(for: UserDefaults.standard.string(forKey: "progressa.accent") ?? ""))
    }

    var body: some Scene {
        WindowGroup {
            root
                .environmentObject(model)
                .environmentObject(model.plans)
                .environmentObject(model.analysis)
                .environment(\.pgAccent, ProgressaAccent.preset(for: accent))
                .tint(ProgressaAccent.preset(for: accent).text)
                .preferredColorScheme(ProgressaThemeMode(rawValue: theme)?.colorScheme)
                .task {
                    #if DEBUG
                    if AnalysisPreview.isActive { return }
                    #endif
                    if ProgressaRootView.isWorkoutPreview {
                        #if DEBUG
                        let workout = ProgressaWorkout(
                            id: "preview", title: "Push Day", createdAt: .now.addingTimeInterval(-1260),
                            exercises: [ProgressaExercise(id: "bench", name: "Bench Press", sets: [
                                ProgressaWorkoutSet(id: "one", weightKg: 60, reps: 10, isWarmup: false),
                                ProgressaWorkoutSet(id: "two", weightKg: 65, reps: 8, isWarmup: false)
                            ])], startedAt: .now.addingTimeInterval(-1260)
                        )
                        model.workouts = [workout]
                        model.workoutRoute = workout.id
                        #endif
                    } else { await model.bootstrap() }
                }
                .onOpenURL { model.handle(url: $0) }
                .onChange(of: scenePhase) { phase in
                    if phase == .active { model.syncLiveActivity(); Task { await model.refreshWorkouts(); await model.plans.sync() } }
                }
        }
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        if AnalysisPreview.isActive { AnalysisPreview() } else { ProgressaRootView() }
        #else
        ProgressaRootView()
        #endif
    }
}
