import Foundation

/// Epley-formula estimated 1-rep max. Shared by the active-session logging logic
/// (ActiveWorkoutSession) and the finished-workout detail screen's own breakdown
/// (RDWorkoutDetailScreen) — one definition, not two copies that could drift apart.
func epley1RM(weight: Double, reps: Int) -> Double {
    guard reps > 0, weight > 0 else { return weight }
    return weight * (1 + Double(reps) / 30.0)
}

/// Converts a number-field's live Double to a rep count without ever trapping: `Int(_:)`
/// crashes on NaN (an in-progress/cleared text field) or on a value outside Int's range (a
/// fat-fingered run of digits on the decimal pad) — both reachable while typing, not just on
/// invalid final input.
func safeRepsCount(_ value: Double) -> Int {
    guard value.isFinite else { return 0 }
    return Int(max(0, min(value, 9_999)))
}

/// Same guard as `safeRepsCount`, for the weight field — a non-finite Double surviving to
/// JSONSerialization.data(withJSONObject:) doesn't throw, it crashes (NSInvalidArgumentException).
func safeWeightKg(_ value: Double) -> Double {
    guard value.isFinite else { return 0 }
    return max(0, min(value, 9_999))
}
