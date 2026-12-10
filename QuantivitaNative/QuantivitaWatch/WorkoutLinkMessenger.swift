import Foundation
import WatchConnectivity

/// Carries the Quantivita workout id (and activity type) from the iPhone to the watch, and
/// the finished HKWorkout's own UUID back from the watch to the iPhone. HKHealthStore's
/// startWatchApp(with:) only launches the watch into a workout configuration — it has no
/// room for app-specific metadata — so this is a second, independent channel next to the
/// HealthKit mirroring session itself. Compiled into both the iOS app and the watch app
/// (see both targets' Sources build phase); only the methods common to WCSession on both
/// platforms are used here.
final class WorkoutLinkMessenger: NSObject, WCSessionDelegate {
    static let shared = WorkoutLinkMessenger()

    /// externalId -> (most recently known) finished HKWorkout UUID, filled in by the watch
    /// once it saves the workout, read by the iPhone side after Finish.
    private(set) var lastKnownContext: [String: Any] = [:]
    var onContextChanged: (([String: Any]) -> Void)?

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Fire-and-forget — delivered even if the counterpart app isn't currently reachable,
    /// which matters here since the watch may still be launching when this is sent.
    func send(_ context: [String: Any]) {
        guard WCSession.isSupported() else { return }
        try? WCSession.default.updateApplicationContext(context)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        lastKnownContext = applicationContext
        onContextChanged?(applicationContext)
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
    #endif
}
