#if DEBUG
import SwiftUI

/// The statistics screens with made-up data and no sign-in or server:
/// `--analysis-preview <strength|index|goals|stats|workouts|exercises|appearance>`, with `--analysis-empty` for a new user
/// and `--analysis-offline` for no connection, and `--pro` for someone with Pro.
struct AnalysisPreview: View {
    private static let arguments = ProcessInfo.processInfo.arguments
    static var isActive: Bool { arguments.contains("--analysis-preview") }

    @StateObject private var model: ProgressaModel

    init() {
        _model = StateObject(wrappedValue: {
            let data = PreviewAnalysisData(
                isEmpty: Self.arguments.contains("--analysis-empty"), isOffline: Self.arguments.contains("--analysis-offline")
            )
            let analysis = AnalysisModel(service: data)
            let model = ProgressaModel(analysis: analysis, subscription: ProPreview.makeModel(Self.arguments.contains("--pro") ? "yearly" : "free"))
            analysis.session = { _ in ProgressaSession(accessToken: "", refreshToken: "", userId: "preview", expiresAt: .distantFuture) }
            model.subscription.session = { _ in ProPreview.session }
            analysis.exerciseLibrary = { PreviewAnalysisData.library }
            analysis.open(userId: "preview")
            return model
        }())
    }

    var body: some View {
        NavigationStack {
            switch UserDefaults.standard.string(forKey: "-analysis-preview") ?? "stats" {
            case "strength": StrengthProgressView()
            case "index": ProgressIndexPage()
            case "goals": WeeklyGoalsView()
            case "workouts": ProgressaWorkoutsView()
            case "exercises": ProgressaCustomExercisesView()
            case "appearance": ProgressaAppearanceView()
            default: ProgressaStatsView()
            }
        }
        .environmentObject(model).environmentObject(model.plans).environmentObject(model.analysis).environmentObject(model.subscription)
        .environmentObject(model.social).environmentObject(model.notifications)
        .task { await model.subscription.refresh() }
    }
}

private struct PreviewAnalysisData: TrainingAnalysisServing {
    var isEmpty = false
    var isOffline = false

    static let lifts: [(id: String, name: String, muscle: String, start: Double, gain: Double)] = [
        ("bench", "Bench Press", "chest", 70, 0.7), ("squat", "Back Squat", "legs", 95, 1.3), ("row", "Barbell Row", "back", 60, 0.5),
        ("press", "Overhead Press", "shoulders", 42, -0.1), ("curl", "Biceps Curl", "biceps", 15, 0.1),
    ]
    static let library = lifts.map { ProgressaExerciseLibraryItem(id: $0.id, name: $0.name, muscleGroup: $0.muscle.capitalized, weightType: .standard, isBuiltin: true) }

    private func check() throws { if isOffline { throw URLError(.notConnectedToInternet) } }
    private func day(_ ago: Int) -> Date { Calendar.current.date(byAdding: .day, value: -ago, to: .now) ?? .now }
    private func text(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func strengthHistory(since: Date, session: ProgressaSession) async throws -> [AnalysisWorkout] {
        try check()
        return isEmpty ? [] : (0..<60).map { index in
            let ago = index * 3 + 1, step = Double(60 - index)
            let exercises = Self.lifts.enumerated().filter { ($0.offset + index) % 2 == 0 }.map { offset, lift in
                let weight = ((lift.start + lift.gain * step / 2 + Double((index * 7) % 5) - 2) / 2.5).rounded() * 2.5
                let reps = index % 11 == 4 ? 14 : 5 + index % 4
                return StrengthExercise(name: lift.name, muscleGroup: lift.muscle, sets: (0..<(3 + (index + offset) % 2)).map { _ in StrengthSet(weightKg: weight, reps: reps) })
            }
            return AnalysisWorkout(id: "log\(index)", title: "Strength", startTime: day(ago), durationMinutes: 55, details: .init(exercises: exercises))
        }
    }

    func progressIndex(from: String?, to: String?, session: ProgressaSession) async throws -> StrengthIndex {
        try check()
        guard !isEmpty else { return StrengthIndex(loggedDates: [], exercises: []) }
        let first = text(day(178)), last = text(day(1))
        let exercises = Self.lifts.map { lift in
            StrengthIndex.Exercise(id: lift.id, name: lift.name, days: lift.id == "curl" ? 1 : 24, baseline: .init(day: first, total: lift.start, reps: 6),
                                   current: .init(day: last, total: lift.start + lift.gain * 30, reps: 6), index: lift.id == "curl" ? 1 : (lift.start + lift.gain * 30) / lift.start)
        }
        return StrengthIndex(loggedDates: stride(from: 178, through: 1, by: -3).map { text(day($0)) }, exercises: exercises)
    }

    func trainingProgress(session: ProgressaSession) async throws -> TrainingProgress {
        try check()
        let calendar = Calendar(identifier: .iso8601)
        let monday = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let weeks = (0..<(isEmpty ? 1 : 8)).map { index -> TrainingProgress.Week in
            let ago = (isEmpty ? 0 : 7) - index, start = calendar.date(byAdding: .day, value: -7 * ago, to: monday) ?? .now
            let today = calendar.dateComponents([.day], from: monday, to: .now).day ?? 0
            let days = (0..<7).map { weekday -> TrainingProgress.Day in
                let trained = !isEmpty && (weekday + index) % 3 == 0
                let status = ago == 0 && weekday > today ? (trained ? "planned" : "rest") : trained ? "done" : index == 3 && weekday == 4 ? "missed" : "rest"
                return .init(date: text(calendar.date(byAdding: .day, value: weekday, to: start) ?? .now), status: status)
            }
            let strengthOk = !isEmpty && index != 2 && ago > 0
            return .init(week: index + 1, start: text(start), current: ago == 0, days: days, strengthSessions: isEmpty ? 0 : strengthOk ? 2 : 1,
                         strengthOk: strengthOk)
        }
        return TrainingProgress(goals: .init(minStrengthSessions: 2), weeks: weeks,
                                strengthStreak: isEmpty ? 0 : 4)
    }
}
#endif
