import Foundation

/// Single source of truth for how a workout's Strava status renders — replacing 5 screens
/// that each independently switched over StravaQueueItem.state with their own slightly
/// different text/colors (RDWorkoutLogScreen, RDWorkoutDetailScreen, RDHealthTodayScreen,
/// RDTrainingTodayScreen, RDTrainingLogScreen). Every per-workout action (Upload/Retry/
/// Fix & upload) opens the same Upload screen (RDUploadScreen) rather than calling the
/// network directly — the Finish screen's "Save & upload" and Sync center's "Upload all
/// ready" are the only two actions that skip that screen, per the redesign's own spec.
/// AppModel/APIClient's actual network calls (queue fetch, upload, retry, poll) were
/// already centralized before this — StravaQueueItem was always the one source of state —
/// what this fixes is the UI layer that kept re-deriving its own label/color/action mapping
/// from it instead of sharing one.
enum StravaUploadService {
    struct Status {
        let chipText: String
        let chipTone: RDInlineStatusChip.Tone
        /// nil while there's nothing to tap (uploading/processing) or nothing left to do
        /// (on Strava — tap the chip itself to open the activity instead, see activityURL).
        let actionTitle: String?
        /// Set only for ready/existing — where tapping the status opens the activity on
        /// Strava rather than starting another upload.
        let activityURL: URL?
    }

    static func status(forWorkoutId workoutId: String, in queue: [StravaQueueItem]) -> Status {
        let item = queue.first { $0.id == workoutId }
        switch item?.state {
        case "ready", "existing":
            let activityURL = item?.activityId.flatMap { URL(string: "https://www.strava.com/activities/\($0)") }
            return Status(chipText: "On Strava", chipTone: .success, actionTitle: nil, activityURL: activityURL)
        case "uploading":
            return Status(chipText: "Uploading…", chipTone: .neutral, actionTitle: nil, activityURL: nil)
        case "processing", "uncertain":
            return Status(chipText: "Checking Strava…", chipTone: .neutral, actionTitle: nil, activityURL: nil)
        case "failed":
            return Status(chipText: item?.error ?? "Upload failed", chipTone: .strava, actionTitle: "Retry", activityURL: nil)
        case "blocked":
            return Status(chipText: "Needs exercise match", chipTone: .strava, actionTitle: "Fix & upload", activityURL: nil)
        default:
            return Status(chipText: "Not on Strava", chipTone: .strava, actionTitle: "Upload", activityURL: nil)
        }
    }
}
