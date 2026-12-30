import Foundation

struct RestTimerSettings: Codable, Equatable {
    static let range: ClosedRange<TimeInterval> = 15...600
    static let step: TimeInterval = 15

    var seconds: TimeInterval = 90
    /// A vibration in the app, a notification outside it.
    var alertEnabled = true
    var startsAfterSet = false
}

/// A running rest. It holds the end time and not a count, so it stays right while the app is
/// suspended, the phone is locked or the app was quit.
struct RestCountdown: Codable, Equatable {
    var startedAt: Date
    var endsAt: Date

    func remaining(at now: Date) -> TimeInterval { max(0, endsAt.timeIntervalSince(now)) }
    func isOver(at now: Date) -> Bool { endsAt <= now }

    static func text(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// How the end of a rest reaches the user.
@MainActor
protocol RestAlerting: AnyObject {
    func schedule(at date: Date)
    func cancel()
    /// The rest ended while the app was in front.
    func playInApp()
}

@MainActor
final class RestTimer: ObservableObject {
    @Published private(set) var countdown: RestCountdown?
    @Published var settings: RestTimerSettings { didSet { if settings != oldValue { settingsChanged() } } }

    /// The user started, changed or stopped the rest here; the other device follows.
    var onChange: (RestCountdown?) -> Void = { _ in }

    private let defaults: UserDefaults
    private let alerts: any RestAlerting
    private let now: () -> Date
    private var ending: Task<Void, Never>?

    static let settingsKey = "progressa.restTimer.settings"
    static let countdownKey = "progressa.restTimer.countdown"

    init(defaults: UserDefaults = .standard, alerts: any RestAlerting, now: @escaping () -> Date = { Date() }) {
        self.defaults = defaults
        self.alerts = alerts
        self.now = now
        settings = Self.read(defaults, Self.settingsKey) ?? RestTimerSettings()
        countdown = Self.read(defaults, Self.countdownKey)
        // The notification already told the user about a rest that ended while the app was away.
        if countdown?.isOver(at: now()) == true { clear() } else { waitForEnd() }
    }

    func start(seconds: TimeInterval? = nil) {
        let start = now()
        run(RestCountdown(startedAt: start, endsAt: start.addingTimeInterval(seconds ?? settings.seconds)))
        onChange(countdown)
    }

    /// Longer or shorter while it runs. Taking off more than is left ends it.
    func add(_ seconds: TimeInterval) {
        guard var running = countdown, !running.isOver(at: now()) else { return }
        running.endsAt = running.endsAt.addingTimeInterval(seconds)
        if running.isOver(at: now()) { stop() } else { run(running); onChange(countdown) }
    }

    func stop() {
        alerts.cancel()
        clear()
        onChange(nil)
    }

    /// Takes over the rest of the other device.
    func adopt(_ value: RestCountdown?) {
        guard value != countdown else { return }
        if let value, !value.isOver(at: now()) { run(value) } else { alerts.cancel(); clear() }
    }

    /// Ends a rest whose time is up. `inFront` is false when the app only just came back.
    func finishIfOver(inFront: Bool) {
        guard countdown?.isOver(at: now()) == true else { return }
        if inFront, settings.alertEnabled { alerts.playInApp() }
        clear()
    }

    private func run(_ value: RestCountdown) {
        countdown = value
        Self.write(value, defaults, Self.countdownKey)
        alerts.cancel()
        if settings.alertEnabled { alerts.schedule(at: value.endsAt) }
        waitForEnd()
    }

    private func clear() {
        ending?.cancel(); ending = nil
        countdown = nil
        defaults.removeObject(forKey: Self.countdownKey)
    }

    private func waitForEnd() {
        ending?.cancel()
        guard let countdown else { return }
        let end = countdown.endsAt
        ending = Task { [weak self] in
            guard let wait = self.map({ end.timeIntervalSince($0.now()) }) else { return }
            try? await Task.sleep(for: .seconds(max(0, wait)))
            guard !Task.isCancelled, let self else { return }
            // Long overdue means the app was suspended: the notification has been shown.
            self.finishIfOver(inFront: self.now().timeIntervalSince(end) < 2)
        }
    }

    private func settingsChanged() {
        Self.write(settings, defaults, Self.settingsKey)
        guard let countdown else { return }
        alerts.cancel()
        if settings.alertEnabled { alerts.schedule(at: countdown.endsAt) }
    }

    private static func read<Value: Decodable>(_ defaults: UserDefaults, _ key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private static func write(_ value: some Encodable, _ defaults: UserDefaults, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}
