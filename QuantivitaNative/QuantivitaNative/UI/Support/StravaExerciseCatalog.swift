import Foundation

/// Strava's fixed strength-exercise list (655 SNAKE_CASE constants, served by
/// AppModel.stravaExerciseTypes / APIClient.stravaExerciseTypes) carries no muscle-group
/// metadata anywhere — not in this repo, not in Strava's API. This is a keyword heuristic
/// chosen in Fase 0 over hand-curating 655 entries; it sections the picker and ranks
/// "Suggested" matches, but is approximate by nature. Wrong placement is cheap to recover
/// from: search still finds the exercise, and a user's pick is remembered via
/// AppModel.mapStravaExercise regardless of which section it was listed under.
enum StravaExerciseCatalog {
    static func displayName(_ raw: String) -> String {
        raw.split(separator: "_").map { $0.capitalized }.joined(separator: " ")
    }

    static func muscleGroup(for raw: String) -> RDMuscleGroup {
        let t = Set(tokens(raw))
        func has(_ words: String...) -> Bool { words.contains { t.contains($0) } }

        if has("CHEST") && has("DIP") { return .chest }
        if has("TRICEP", "TRICEPS") { return .triceps }
        if has("CHIN") || has("PULLUP", "PULLUPS") || (has("PULL") && has("UP")) { return .back }
        if has("BICEP", "BICEPS", "CURL") && !has("LEG", "LEGS", "HAMSTRING", "WRIST", "CALF") { return .biceps }
        if raw == "Z_PRESS" || has("SHOULDER", "SHOULDERS", "DELT", "DELTOID", "ARNOLD", "LATERAL", "UPRIGHT", "OVERHEAD", "MILITARY") { return .shoulders }
        if has("CHEST", "BENCH", "PEC", "FLY", "FLYE", "PULLOVER") { return .chest }
        // "Back squat" names the technique (a bar position), not the target muscle.
        if has("BACK", "LAT", "LATS", "ROW", "ROWS", "ROWING", "PULLDOWN", "DEADLIFT", "SHRUG", "TRAP", "TRAPS", "SUPERMAN")
            && !has("SQUAT", "SQUATS") { return .back }
        if has("DIP") { return .triceps }
        if has("GLUTE", "GLUTES", "HIP", "THRUST", "ABDUCTOR", "ABDUCTION") { return .glutes }
        if has("LEG", "LEGS") && has("RAISE") && !has("CALF") { return .core }
        if has("QUAD", "QUADS", "HAMSTRING", "HAMSTRINGS", "CALF", "CALVES", "LEG", "LEGS", "SQUAT", "SQUATS", "LUNGE", "LUNGES", "STEPUP") { return .legs }
        if has("AB", "ABS", "ABDOMINAL", "CORE", "CRUNCH", "PLANK", "OBLIQUE", "OBLIQUES", "SITUP", "SITUPS", "ROLLOUT", "WOODCHOP") { return .core }
        if has("BURPEE", "CLEAN", "SNATCH", "THRUSTER", "KETTLEBELL", "SLED", "SPRINT", "BIKE", "ASSAULT", "ROWER", "SWIM", "JUMP", "LADDER", "CIRCUIT") { return .fullBody }
        return .other
    }

    /// Case-insensitive substring search on the humanized name, as the handoff spec
    /// requires ("incl" must find "Incline Bench Press").
    static func matches(query: String, raw: String) -> Bool {
        guard !query.isEmpty else { return true }
        return displayName(raw).range(of: query, options: .caseInsensitive) != nil
    }

    /// Deterministic "Suggested" ranking: token overlap with the free-text exercise name,
    /// boosted when the candidate falls in the same muscle group. No ML — see Fase 0 plan.
    static func suggestions(
        exerciseName: String,
        muscleGroup: RDMuscleGroup?,
        from candidates: [String],
        limit: Int = 5
    ) -> [String] {
        let queryTokens = Set(normalize(exerciseName))
        guard !queryTokens.isEmpty else { return [] }
        func score(_ raw: String) -> Int {
            let candidateTokens = Set(tokens(raw))
            var value = candidateTokens.intersection(queryTokens).count * 10
            if let muscleGroup, muscleGroup == Self.muscleGroup(for: raw) { value += 3 }
            return value
        }
        return candidates
            .map { ($0, score($0)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map(\.0)
    }

    private static func tokens(_ raw: String) -> [String] { raw.split(separator: "_").map(String.init) }

    private static func normalize(_ name: String) -> [String] {
        name.uppercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
