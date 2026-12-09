import Foundation

/// Epley-formula estimated 1-rep max. Shared by the active-session logging logic
/// (ActiveWorkoutSession) and the finished-workout detail screen's own breakdown
/// (RDWorkoutDetailScreen) — one definition, not two copies that could drift apart.
func epley1RM(weight: Double, reps: Int) -> Double {
    guard reps > 0, weight > 0 else { return weight }
    return weight * (1 + Double(reps) / 30.0)
}
