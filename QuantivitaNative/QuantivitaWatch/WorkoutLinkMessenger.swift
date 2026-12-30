import Foundation
import WatchConnectivity

/// What the watch's Home screen shows, sent from the iPhone whenever it changes. The watch has no
/// HealthKit/scoring access of its own for Body Battery/recovery/sleep (that's computed from a
/// much wider slice of Health data than a watch app can read), so it is relayed.
struct WatchSessionSnapshot: Codable {
    var bodyBatteryPercent: Int?
    var recoveryPercent: Int?
    var sleepLabel: String?
    /// Short Body Battery band text ("Strong/Steady/Low energy reserve") for the Home
    /// screen and, relayed on into BodyBatterySharedState, the complication/widget (screen
    /// 34) — not the long sentence-form summary DailyScoringEngine also computes.
    var bodyBatteryTip: String?

    static let contextKey = "sessionSnapshot"

    var asContextValue: [String: Any] {
        guard let data = try? JSONEncoder().encode(self), let json = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        return [Self.contextKey: json]
    }

    static func decode(from context: [String: Any]) -> WatchSessionSnapshot? {
        guard let json = context[contextKey], let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(WatchSessionSnapshot.self, from: data)
    }
}

/// The WatchConnectivity channel between the iPhone and the watch app, next to HealthKit's own
/// mirroring session. Compiled into both apps; only the methods common to WCSession on both
/// platforms are used here.
final class WorkoutLinkMessenger: NSObject, WCSessionDelegate {
    static let shared = WorkoutLinkMessenger()

    /// The newest known state: what the watch's Home screen shows, and the id and type of a
    /// mindful session the iPhone starts. Context fits because only the newest value matters.
    private(set) var lastKnownContext: [String: Any] = [:]
    var onContextChanged: (([String: Any]) -> Void)?

    /// One-shot messages (a mindful session was saved, or must end) that each have to arrive
    /// once. transferUserInfo queues them in order and retries until delivered, even across a
    /// relaunch. Every handler sees every event and ignores the kinds it doesn't know.
    private var eventHandlers: [([String: Any]) -> Void] = []
    func addEventHandler(_ handler: @escaping ([String: Any]) -> Void) {
        eventHandlers.append(handler)
    }

    /// updateApplicationContext replaces the whole context, so each `send` is merged onto what was
    /// last sent: one feature's keys must not wipe another's.
    private var lastSentContext: [String: Any] = [:]

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Fire-and-forget — delivered even if the counterpart app isn't currently reachable,
    /// which matters here since the watch may still be launching when this is sent. Merges
    /// onto the previously sent keys rather than replacing them outright (see
    /// `lastSentContext`); only the latest value for any given key is ever delivered — see
    /// `sendEvent` for anything where an earlier call must not be dropped.
    func send(_ context: [String: Any]) {
        guard WCSession.isSupported() else { return }
        lastSentContext.merge(context) { _, new in new }
        try? WCSession.default.updateApplicationContext(lastSentContext)
    }

    /// Reads whatever was last sent, applies `mutate`, and sends the result back. The snapshot is
    /// one JSON blob under one context key, so `send` can't merge its fields one by one.
    func updateSessionSnapshot(_ mutate: (inout WatchSessionSnapshot) -> Void) {
        var snapshot = WatchSessionSnapshot.decode(from: lastSentContext) ?? WatchSessionSnapshot()
        mutate(&snapshot)
        send(snapshot.asContextValue)
    }

    /// Queued, ordered, retried-until-delivered — for one-shot actions a later update must
    /// never silently replace. See `send` for continuously
    /// superseded state instead.
    func sendEvent(_ event: [String: Any]) {
        guard WCSession.isSupported() else { return }
        WCSession.default.transferUserInfo(event)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        lastKnownContext = applicationContext
        onContextChanged?(applicationContext)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        for handler in eventHandlers { handler(userInfo) }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
    #endif
}
