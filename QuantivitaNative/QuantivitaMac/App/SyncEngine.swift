import AppKit
import Foundation
import Observation

/// Keeps the dashboard current without anyone pressing anything.
/// It shows the stored copy at once, listens to the server, and after a lost connection
/// connects again and fetches what it missed.
@MainActor
@Observable
final class SyncEngine {
    private(set) var server: ServerDashboard?
    /// The last request to the server succeeded.
    private(set) var reachable = false
    /// The first answer has not arrived and nothing was stored.
    private(set) var loading = true
    /// True while a sync the user asked for is running.
    private(set) var syncing = false
    /// When the server last answered a check, also when nothing had changed.
    private(set) var lastChecked: Date?
    /// The token was refused: the app goes back to the sign-in screen.
    private(set) var refused = false
    /// Workouts that arrived while the app was open, marked "New" for a while.
    private(set) var newIDs: Set<String> = []
    /// Heart rate and route of the workouts that were opened.
    private(set) var details: [String: WorkoutDetail] = [:]
    /// The workout in progress. Never stored: after a restart it comes from the server again.
    private(set) var live: LiveWorkout?
    private(set) var body: BodyMeasurements?

    private let account: MacSession
    private let client = ServerClient()
    private var tasks: [Task<Void, Never>] = []
    private var fetching = false
    private var fetchAgain = false
    private var observer: NSObjectProtocol?

    init(account: MacSession) {
        self.account = account
        if let data = try? Data(contentsOf: Self.file(account)), let stored = try? ServerDashboard.decode(data) {
            server = stored
            loading = false
        }
    }

    /// The stored copy: so the app shows the last state at once, also without a connection.
    /// It lives in the app's own container on this Mac and is removed on sign-out.
    private static func file(_ account: MacSession) -> URL {
        let folder = URL.applicationSupportDirectory.appending(path: "Quantivita", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = account.accountId.replacing(/[^A-Za-z0-9_-]/, with: "_")
        return folder.appending(path: "dashboard-\(name).json")
    }

    private static func bodyFile(_ account: MacSession) -> URL {
        let name = account.accountId.replacing(/[^A-Za-z0-9_-]/, with: "_")
        return file(account).deletingLastPathComponent().appending(path: "body-\(name).json")
    }

    /// Shows the stored measurements at once, then the server's. A failed fetch leaves what is shown.
    func fetchBody() async {
        let file = Self.bodyFile(account)
        if body == nil, let data = try? Data(contentsOf: file), let stored = try? BodyMeasurements.decode(data) { body = stored }
        guard !refused, let data = try? await client.bodyMeasurements(account), let fresh = try? BodyMeasurements.decode(data) else { return }
        if fresh != body { body = fresh }
        try? data.write(to: file, options: .atomic)
    }

    private static func detailFile(_ account: MacSession, _ id: String) -> URL {
        let name = "\(account.accountId)-\(id)".replacing(/[^A-Za-z0-9_-]/, with: "_")
        return file(account).deletingLastPathComponent().appending(path: "workout-\(name).json")
    }

    /// Removes everything this account stored on this Mac, routes included.
    static func removeStored(_ account: MacSession) {
        let folder = file(account).deletingLastPathComponent()
        let prefix = "workout-" + account.accountId.replacing(/[^A-Za-z0-9_-]/, with: "_") + "-"
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where url.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: url)
        }
        try? FileManager.default.removeItem(at: bodyFile(account))
        try? FileManager.default.removeItem(at: file(account))
    }

    /// Fetches what was measured along one workout. Without a connection the stored copy is used.
    func loadDetail(_ id: String) async {
        let file = Self.detailFile(account, id)
        if details[id] == nil, let data = try? Data(contentsOf: file), let stored = try? WorkoutDetail.decode(data) { details[id] = stored }
        guard !refused, let data = try? await client.workoutDetail(account, id: id), let fresh = try? WorkoutDetail.decode(data) else { return }
        details[id] = fresh
        try? data.write(to: file, options: .atomic)
    }

    /// Everything the five-minute check does, on request.
    func syncNow() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        await fetch()
        await fetchLive()
        await fetchBody()
    }

    func start() {
        guard tasks.isEmpty else { return }
        tasks.append(Task { [weak self] in await self?.listenForever() })
        // A check every five minutes, in case a message from the server was missed.
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await self?.fetch()
                await self?.fetchLive()
                await self?.fetchBody()
            }
        })
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.fetch(); await self?.fetchBody() }
        }
        Task { await fetch(); await fetchBody() }
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    private func listenForever() async {
        var wait = 1.0
        while !Task.isCancelled, !refused {
            do {
                try await client.listen(account, connected: { [weak self] in
                    // Anything that changed while the connection was down is fetched now.
                    await self?.fetch()
                    await self?.fetchLive()
                }, changed: { [weak self] what in
                    // A live report comes every few seconds and changes nothing in the dashboard.
                    if what == "live" { await self?.fetchLive() } else { await self?.fetch() }
                    // A new weight arrives with the health data.
                    if what == "health" { await self?.fetchBody() }
                })
                wait = 1
            } catch ServerError.refused {
                refused = true
                return
            } catch {
                reachable = false
            }
            try? await Task.sleep(for: .seconds(wait))
            wait = min(wait * 2, 30)
        }
    }

    /// Fetches the workout in progress. When it has ended it disappears here; the finished workout
    /// follows by itself through the dashboard.
    func fetchLive() async {
        guard !refused, let data = try? await client.live(account) else { return }
        // An answer that cannot be read leaves what is shown alone; "nothing in progress" clears it.
        guard let answer = try? LiveWorkout.Answer(data) else { return }
        live = answer.live?.state == .ended ? nil : answer.live
    }

    /// Fetches the dashboard. Calls that arrive during a fetch become one more fetch after it.
    func fetch() async {
        guard !refused else { return }
        if fetching { fetchAgain = true; return }
        fetching = true
        defer { fetching = false }
        repeat {
            fetchAgain = false
            do {
                if let data = try await client.dashboard(account, revision: server?.revision) {
                    let fresh = try ServerDashboard.decode(data)
                    if let previous = server { markNew(Set(fresh.workouts.map(\.id)).subtracting(previous.workouts.map(\.id))) }
                    server = fresh
                    try? data.write(to: Self.file(account), options: .atomic)
                }
                reachable = true
                loading = false
                lastChecked = Date()
            } catch ServerError.refused {
                refused = true
            } catch is CancellationError {
                return
            } catch {
                reachable = false
                loading = false
            }
        } while fetchAgain && !refused
    }

    private func markNew(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        newIDs.formUnion(ids)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            self?.newIDs.subtract(ids)
        }
    }
}
