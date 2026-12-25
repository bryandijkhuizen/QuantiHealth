import Foundation
import WatchConnectivity

/// Carries the Quantivita workout id (and activity type) from the iPhone to the watch, and
/// the finished HKWorkout's own UUID back from the watch to the iPhone. HKHealthStore's
/// startWatchApp(with:) only launches the watch into a workout configuration — it has no
/// room for app-specific metadata — so this is a second, independent channel next to the
/// HealthKit mirroring session itself. Compiled into both the iOS app and the watch app
/// (see both targets' Sources build phase); only the methods common to WCSession on both
/// platforms are used here.
/// What the watch's idle (Home) and in-workout (Active/Log set) screens show, sent from the
/// iPhone whenever it changes — Deel C screens 28/30. The watch has no HealthKit/scoring
/// access of its own for Body Battery/recovery/sleep (that's computed from a much wider
/// slice of Health data than a watch app can read), and no account/API access to know which
/// exercise or set is current, so all of it is relayed rather than recomputed here.
struct WatchSessionSnapshot: Codable {
    var bodyBatteryPercent: Int?
    var recoveryPercent: Int?
    var sleepLabel: String?
    /// Short Body Battery band text ("Strong/Steady/Low energy reserve") for the Home
    /// screen and, relayed on into BodyBatterySharedState, the complication/widget (screen
    /// 34) — not the long sentence-form summary DailyScoringEngine also computes.
    var bodyBatteryTip: String?
    var workoutTitle: String?
    var exerciseId: String?
    var exerciseName: String?
    var setNumber: Int?
    var setTotal: Int?
    var lastSetLabel: String?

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

/// A set logged on the watch's Log Set screen (Deel C screen 31), relayed to the iPhone to
/// commit into ActiveWorkoutSession. `clientId` becomes the set's own ActiveSetDraft.id on
/// both sides, so a retried/duplicate delivery of the same event (transferUserInfo is
/// at-least-once) is recognized as the same set rather than logged twice — "Geen dubbele
/// sets bij gelijktijdige invoer (client-id per set)".
struct WatchLoggedSetEvent: Codable {
    static let kind = "setLogged"
    var clientId: UUID
    var workoutId: String
    var exerciseId: String
    var weightKg: Double
    var reps: Int
    var rir: Double?

    var asEventPayload: [String: Any] {
        guard let data = try? JSONEncoder().encode(self),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return ["kind": Self.kind, "payload": json]
    }

    static func decode(from event: [String: Any]) -> WatchLoggedSetEvent? {
        guard event["kind"] as? String == kind,
              let payload = event["payload"],
              let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return try? JSONDecoder().decode(WatchLoggedSetEvent.self, from: data)
    }
}

/// "Next exercise" tapped on the watch's Pause/End screen (Deel C screen 32) — the watch has
/// no server/account access of its own to decide exercise order, so this just asks the
/// iPhone's ActiveWorkoutSession (the real source of truth for "which exercise is current")
/// to rotate its own exercise list.
struct WatchNextExerciseEvent: Codable {
    static let kind = "nextExercise"
    var workoutId: String

    var asEventPayload: [String: Any] { ["kind": Self.kind, "payload": ["workoutId": workoutId]] }

    static func decode(from event: [String: Any]) -> WatchNextExerciseEvent? {
        guard event["kind"] as? String == kind,
              let payload = event["payload"] as? [String: Any],
              let workoutId = payload["workoutId"] as? String else { return nil }
        return WatchNextExerciseEvent(workoutId: workoutId)
    }
}

/// "Strength"/"Run" tapped on the watch's Start screen (Deel C screen 29) — the watch has
/// no server/account access to create a Quantivita training workout itself, so this asks
/// the iPhone to do it. The iPhone's existing ActiveWorkoutSession.start() already wakes the
/// watch via HKHealthStore.startWatchApp(with:) carrying the real workout id as externalId
/// once it succeeds (the same path an iPhone-initiated start already uses), so no reply
/// event is needed here — QuantivitaWatchDelegate.handle(_:) picks that id up the same way
/// either way. See WatchStartScreen for the client-side timeout that falls back to a
/// local-only (unlinked) session if the iPhone doesn't answer.
/// The watch's latest GPS fix during an outdoor workout, sent to the iPhone over the mirrored
/// workout session so Quantivita for Mac can draw the route while it is being run.
struct WatchLivePosition: Codable, Equatable {
    var latitude: Double
    var longitude: Double

    var encoded: Data? { try? JSONEncoder().encode(self) }
    static func decode(_ data: Data) -> WatchLivePosition? { try? JSONDecoder().decode(WatchLivePosition.self, from: data) }
}

struct WatchStartWorkoutRequest: Codable {
    static let kind = "startWorkoutRequest"
    var title: String
    var activityTypeRaw: UInt

    var asEventPayload: [String: Any] { ["kind": Self.kind, "payload": ["title": title, "activityTypeRaw": activityTypeRaw]] }

    static func decode(from event: [String: Any]) -> WatchStartWorkoutRequest? {
        guard event["kind"] as? String == kind,
              let payload = event["payload"] as? [String: Any],
              let title = payload["title"] as? String,
              let raw = payload["activityTypeRaw"] as? UInt else { return nil }
        return WatchStartWorkoutRequest(title: title, activityTypeRaw: raw)
    }
}

/// Dec 11 handoff part 3 — "Auto-start rest" (Menu › Settings) fires this right after the
/// watch logs a set, so the iPhone's own ActiveWorkoutSession.startRest() (the only rest
/// timer that exists today) starts with the configured duration, rather than needing a
/// second, watch-side rest timer built from scratch.
struct WatchStartRestEvent: Codable {
    static let kind = "startRest"
    var seconds: Double

    var asEventPayload: [String: Any] { ["kind": Self.kind, "payload": ["seconds": seconds]] }

    static func decode(from event: [String: Any]) -> WatchStartRestEvent? {
        guard event["kind"] as? String == kind,
              let payload = event["payload"] as? [String: Any],
              let seconds = payload["seconds"] as? Double else { return nil }
        return WatchStartRestEvent(seconds: seconds)
    }
}

/// Sent by the watch the moment it saves a workout, so the iPhone can put it in the log and
/// on the backend right away instead of waiting for the HKWorkout to sync over to the
/// phone's Health store. `hkWorkoutUUID` is the saved HKWorkout's UUID — the same id the
/// HealthKit anchored sync uses later, so the later full row replaces this one.
struct WatchFinishedWorkoutEvent: Codable, Equatable {
    static let kind = "workoutFinished"
    var hkWorkoutUUID: String
    var externalId: String?
    var title: String?
    var activityTypeRaw: UInt
    var start: Date
    var end: Date
    var durationSeconds: Double
    var energyKcal: Double
    var distanceMeters: Double
    var averageHeartRate: Double?
    var maxHeartRate: Double?
    var finishedAt: Date
    /// GPS points the watch attached as the workout's route (outdoor sessions only). 0/nil
    /// means the iPhone should attach its own recorded route instead.
    var routePointCount: Int? = nil

    var asEventPayload: [String: Any] {
        ["kind": Self.kind, "payload": (try? JSONEncoder().encode(self)) ?? Data()]
    }

    static func decode(from event: [String: Any]) -> WatchFinishedWorkoutEvent? {
        guard event["kind"] as? String == kind, let data = event["payload"] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchFinishedWorkoutEvent.self, from: data)
    }
}

final class WorkoutLinkMessenger: NSObject, WCSessionDelegate {
    static let shared = WorkoutLinkMessenger()

    /// externalId -> (most recently known) finished HKWorkout UUID, filled in by the watch
    /// once it saves the workout, read by the iPhone side after Finish. Also carries the
    /// latest "what's on screen right now" snapshot (current exercise/set, Body Battery for
    /// the watch's idle screens) — context is the right transport for all of that because
    /// only the newest value ever matters; an earlier one being superseded before delivery
    /// is fine.
    private(set) var lastKnownContext: [String: Any] = [:]
    var onContextChanged: (([String: Any]) -> Void)?

    /// Discrete actions — "a set was logged", "the active exercise changed" — where losing
    /// one to a later update winning (as context would) is wrong: each needs to arrive and
    /// be applied once. transferUserInfo queues them in order and keeps retrying until
    /// delivered, even across an app relaunch, unlike sendMessage which needs the
    /// counterpart reachable right now.
    ///
    /// Several independent features each decode their own event kind out of the same stream
    /// (workout set-logging on one side, Mindfulness's end/save command on the other) — a
    /// single `var onEventReceived` would have the later feature to register silently
    /// overwrite the earlier one's handler. `addEventHandler` instead keeps a list, so every
    /// registered feature's handler always runs, each ignoring events it doesn't recognize.
    private var eventHandlers: [([String: Any]) -> Void] = []
    func addEventHandler(_ handler: @escaping ([String: Any]) -> Void) {
        eventHandlers.append(handler)
    }

    /// Dec 11 handoff part 3 — fires whenever the other side's WatchAppSettings arrive via
    /// context, same delivery as `onContextChanged` (context carries both the session
    /// snapshot and settings under their own keys in one dictionary) but pre-decoded for
    /// WatchAppSettingsStore.
    var onSettingsChanged: ((WatchAppSettings) -> Void)?

    /// updateApplicationContext replaces the whole context in one call, but several
    /// independent features (externalId at start, the finish-time summary metadata, the
    /// idle/active session snapshot) each call `send` with only the keys they own — merging
    /// onto what was last SENT (not received) keeps one feature's send from wiping another's
    /// keys it never touched.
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

    /// Reads whatever was last sent, applies `mutate` to just the fields the caller owns,
    /// and sends the merged snapshot back — so AppModel's idle Body Battery/recovery/sleep
    /// and ActiveWorkoutSession's current exercise/set never stomp on each other's half of
    /// the same struct (it's encoded as one JSON blob under one context key, so the
    /// top-level merge in `send` can't merge their individual fields on its own).
    func updateSessionSnapshot(_ mutate: (inout WatchSessionSnapshot) -> Void) {
        var snapshot = WatchSessionSnapshot.decode(from: lastSentContext) ?? WatchSessionSnapshot()
        mutate(&snapshot)
        send(snapshot.asContextValue)
    }

    /// Queued, ordered, retried-until-delivered — for one-shot actions a later update must
    /// never silently replace (set logged, exercise switched). See `send` for continuously
    /// superseded state instead.
    func sendEvent(_ event: [String: Any]) {
        guard WCSession.isSupported() else { return }
        WCSession.default.transferUserInfo(event)
    }

    /// For an event that should reach the iPhone *now*: sendMessage wakes the iOS app in the
    /// background when it's reachable; otherwise (or if that fails) it falls back to the
    /// queued transferUserInfo, delivered the next time the iPhone app runs. Handlers must be
    /// idempotent — a failed sendMessage may still have been delivered.
    func sendUrgentEvent(_ event: [String: Any]) {
        guard WCSession.isSupported() else { return }
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            sendEvent(event)
            return
        }
        WCSession.default.sendMessage(event, replyHandler: nil) { [weak self] _ in self?.sendEvent(event) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        for handler in eventHandlers { handler(message) }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        lastKnownContext = applicationContext
        onContextChanged?(applicationContext)
        if let settings = WatchAppSettings.decode(from: applicationContext) { onSettingsChanged?(settings) }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        for handler in eventHandlers { handler(userInfo) }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
    #endif
}

extension WorkoutLinkMessenger: WatchAppSettingsSyncing {
    func sendSettings(_ settings: WatchAppSettings) { send(settings.asContextValue) }
}
