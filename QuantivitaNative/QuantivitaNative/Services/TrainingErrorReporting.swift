import os

/// Friendly, never-raw error messages for the Training write-parity flow. The server's real
/// error (Postgres code included) always goes to the console via this logger; the UI only
/// ever sees a generic, retryable message, so a server-side bug doesn't leak as e.g. "null
/// value in column "id" ... violates not-null constraint" in front of the user. There is no
/// crash-reporting SDK wired into this app yet, so the system log (visible in Console.app /
/// Xcode, and in `log show` on a device) is the best available durable sink today.
let trainingLog = Logger(subsystem: "com.bryandijkh.quantivita", category: "training")

/// Step-by-step trace for the workout-save flow (local mutation, server sync, Progressa
/// finish, UI update) — a separate category from `trainingLog`'s error-only logging, so a
/// future crash there can be placed at the exact step immediately, rather than reconstructed
/// from a stack trace alone (as the RDActiveWorkoutScreen.weightBinding index-out-of-range
/// crash in TestFlight build 57 had to be).
let workoutSaveLog = Logger(subsystem: "com.bryandijkh.quantivita", category: "workout-save")

/// Logs the real error and returns the copy to show instead. `kept` should say what already
/// happened locally and will still sync, e.g. "Your workout is kept on this device and will
/// sync when it can." — never claim that when nothing was actually saved locally.
func trainingFriendlyMessage(_ action: String, error: Error, kept: String? = nil) -> String {
    trainingLog.error("\(action, privacy: .public) failed: \(String(describing: error), privacy: .public)")
    let suffix = kept.map { " \($0)" } ?? ""
    return "Couldn't \(action).\(suffix)"
}
