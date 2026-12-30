import CryptoKit
import Foundation

/// Training plans moved to Progressa. Older versions kept a copy per account on this device and
/// uploaded it after every change; this sends whatever such a version left behind and then deletes
/// the file. The file stays until the server has accepted it.
///
/// Works on plain JSON, so none of the old plan models are needed. Can go once every install has
/// been updated past this version.
struct PlanHandoff {
    struct API {
        var fetch: () async throws -> Data
        var upload: (Data) async throws -> Void
    }

    struct Outcome: Equatable {
        /// The planned sessions from today on were not the same here and on the server.
        var calendarDiffers = false
    }

    private let directory: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Quantivita", isDirectory: true)) {
        self.directory = directory
    }

    /// Nil when this device has nothing left for the account. Throws, and keeps the file, when it
    /// can't be read (locked iPhone) or the server can't be reached.
    func run(accountId: String, api: API, now: Date = .now) async throws -> Outcome? {
        let file = fileURL(accountId: accountId)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let local = try Self.object(Data(contentsOf: file))
        guard ["plans", "sessions", "templates", "deletedPlanIds"].contains(where: { !((local[$0] as? [Any]) ?? []).isEmpty }) else {
            try FileManager.default.removeItem(at: file)
            return nil
        }
        let server = try Self.object(await api.fetch())
        let merged = Self.merge(local: local, server: server, now: now)
        try await api.upload(JSONSerialization.data(withJSONObject: merged.body))
        try FileManager.default.removeItem(at: file)
        return merged.outcome
    }

    func clear(accountId: String) {
        try? FileManager.default.removeItem(at: fileURL(accountId: accountId))
    }

    func fileURL(accountId: String) -> URL {
        let digest = SHA256.hash(data: Data(accountId.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("training-plans-\(digest).json")
    }

    /// The server settles plans by revision, but takes sessions and templates over as uploaded.
    /// Progressa changes those too, so the server's version of each wins here and only the ones it
    /// doesn't know are added.
    static func merge(local: [String: Any], server: [String: Any], now: Date) -> (body: [String: Any], outcome: Outcome) {
        let local = isoDates(local) as? [String: Any] ?? local
        func rows(_ source: [String: Any], _ key: String) -> [[String: Any]] { source[key] as? [[String: Any]] ?? [] }
        func union(_ key: String) -> [[String: Any]] {
            let known = Set(rows(server, key).compactMap { $0["id"] as? String })
            return rows(server, key) + rows(local, key).filter { !known.contains($0["id"] as? String ?? "") }
        }
        let body: [String: Any] = [
            "plans": rows(local, "plans"), "sessions": union("sessions"), "templates": union("templates"),
            "deletedPlanIds": local["deletedPlanIds"] as? [String] ?? [],
        ]
        let differs = upcoming(rows(local, "sessions"), now: now) != upcoming(rows(server, "sessions"), now: now)
        return (body, Outcome(calendarDiffers: differs))
    }

    /// Session id and day, for the sessions from today on.
    private static func upcoming(_ sessions: [[String: Any]], now: Date) -> [String: Date] {
        let today = Calendar.current.startOfDay(for: now)
        return sessions.reduce(into: [:]) { result, session in
            guard let id = session["id"] as? String, let date = (session["date"] as? String).flatMap(date), date >= today else { return }
            result[id] = Calendar.current.startOfDay(for: date)
        }
    }

    private static let dateKeys: Set<String> = ["createdAt", "reviewedAt", "updatedAt", "editedByUserAt", "date"]

    /// The file holds dates as seconds since 2001; the server wants ISO 8601.
    private static func isoDates(_ value: Any) -> Any {
        if let list = value as? [Any] { return list.map(isoDates) }
        guard let object = value as? [String: Any] else { return value }
        return Dictionary(uniqueKeysWithValues: object.map { key, value -> (String, Any) in
            if dateKeys.contains(key), let seconds = value as? Double {
                return (key, Date(timeIntervalSinceReferenceDate: seconds).ISO8601Format())
            }
            return (key, isoDates(value))
        })
    }

    private static func date(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        return object
    }
}
