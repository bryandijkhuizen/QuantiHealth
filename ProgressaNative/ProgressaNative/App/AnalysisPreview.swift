#if DEBUG
import SwiftUI

/// The statistics screens with made-up data and no sign-in or server:
/// `--analysis-preview <strength|index|performance|goals|stats|workouts>`, with `--analysis-empty`
/// for a new user, `--analysis-offline` for no connection and `--analysis-permission` before Apple
/// Health was asked for.
struct AnalysisPreview: View {
    private static let arguments = ProcessInfo.processInfo.arguments
    static var isActive: Bool { arguments.contains("--analysis-preview") }

    @StateObject private var model: ProgressaModel

    init() {
        _model = StateObject(wrappedValue: {
            let data = PreviewAnalysisData(
                isEmpty: Self.arguments.contains("--analysis-empty"), isOffline: Self.arguments.contains("--analysis-offline"),
                asksPermission: Self.arguments.contains("--analysis-permission")
            )
            let analysis = AnalysisModel(service: data, healthService: data)
            let model = ProgressaModel(analysis: analysis)
            analysis.session = { _ in ProgressaSession(accessToken: "", refreshToken: "", userId: "preview", expiresAt: .distantFuture) }
            analysis.exerciseLibrary = { PreviewAnalysisData.library }
            analysis.open(userId: "preview")
            return model
        }())
    }

    var body: some View {
        NavigationStack {
            switch UserDefaults.standard.string(forKey: "-analysis-preview") ?? "stats" {
            case "strength": StrengthProgressView()
            case "index": ProgressIndexView()
            case "performance": PerformanceView()
            case "goals": WeeklyGoalsView()
            case "workouts": ProgressaWorkoutsView()
            default: ProgressaStatsView()
            }
        }
        .environmentObject(model).environmentObject(model.plans).environmentObject(model.analysis)
    }
}

private struct PreviewAnalysisData: TrainingAnalysisServing, AnalysisHealthServing {
    var isEmpty = false
    var isOffline = false
    var asksPermission = false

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
            return AnalysisWorkout(id: "log\(index)", title: "Strength", startTime: day(ago), durationMinutes: 55, typeCode: 5, details: .init(exercises: exercises))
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
                         runs: [], strengthOk: strengthOk, runOk: index % 3 != 1, weekOk: strengthOk && index % 3 != 1)
        }
        return TrainingProgress(goals: .init(minStrengthSessions: 2, longRunKm: 10, shortRunKm: 5, shortRunsNeeded: 2), weeks: weeks,
                                strengthStreak: isEmpty ? 0 : 4, weeksOk: isEmpty ? 0 : 4, weeksCompleted: isEmpty ? 0 : 7)
    }

    func performance(session: ProgressaSession) async throws -> PerformanceData {
        try check()
        guard !isEmpty else { return PerformanceData() }
        let power = (0..<12).map { index -> (String, StravaPower) in
            let less = Double(index)
            let best: [String: Double?] = ["5": 690 + Double(index * 9 % 40), "60": 410 - less, "300": 305 - less, "1200": 262, "3600": index == 3 ? 238 : nil]
            return ("ride\(index)", StravaPower(status: "matched", bestPowerWatts: best, normalizedPowerWatts: 205 - less * 1.5, averageHeartRate: 141))
        }
        return PerformanceData(stravaConnected: true, ftpWatts: 250, power: Dictionary(uniqueKeysWithValues: power))
    }

    func matchStrava(_ workouts: [AnalysisWorkout], session: ProgressaSession) async throws -> [String: StravaPower] { [:] }

    func needsPermission() async -> Bool { asksPermission }
    func requestPermission() async throws {}
    func activities(since: Date) async -> [AnalysisWorkout] {
        guard !isEmpty else { return [] }
        let runs = (0..<14).map { index -> AnalysisWorkout in
            let kilometres = index == 6 ? 22 : 6 + index % 5 * 2
            let pace = 318 + Double(index) * 2, distance = Double(kilometres) * 1000
            let splits = (0..<kilometres).map { KilometerSplit(distanceMeters: 1000, durationSeconds: pace + Double($0 % 4) * 3) }
            return AnalysisWorkout(id: "run\(index)", title: "Running", startTime: day(index * 6 + 2), durationMinutes: distance / 1000 * pace / 60,
                                   distanceMeters: distance, averageHeartRate: 148, typeCode: 1, kilometerSplits: splits)
        }
        let rides = (0..<12).map { AnalysisWorkout(id: "ride\($0)", title: "Cycling", startTime: day($0 * 7 + 3), durationMinutes: 75, distanceMeters: 34_000, averageHeartRate: 142, typeCode: 3) }
        return (runs + rides).filter { $0.startTime >= since }
    }
}
#endif
