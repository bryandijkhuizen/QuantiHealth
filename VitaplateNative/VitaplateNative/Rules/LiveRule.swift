import Foundation

/// The live connection with the server: it keeps one request open and sends a line as soon as
/// something changes for this account, so Vitaplate does not wait for the next time it opens.
enum LiveRule {
    /// What Vitaplate syncs after a line from the server.
    enum Part: Hashable, Sendable {
        /// The plan proposal an assistant left.
        case food
        /// The shared Vita profile and what Quantivita knows about the body.
        case profile
    }

    /// What the connection itself reports once it is open; the server never sends this as a change.
    static let connected = "connected"

    /// What changed according to one line ("profile", "quantivita", "vitaplate"), or nil for an
    /// empty line or one that only keeps the connection awake.
    static func event(in line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let what = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        return what.isEmpty ? nil : what
    }

    /// What to sync for an event. After a lost connection everything is read once, because a
    /// change may have been missed. Changes that belong to another Vita app are left alone.
    static func parts(for event: String, reconnected: Bool) -> Set<Part> {
        switch event {
        case connected: reconnected ? [.food, .profile] : []
        case "vitaplate": [.food]
        case "profile", "quantivita": [.profile]
        default: []
        }
    }

    /// How long to wait before trying again: 2, 4, 8 … seconds, a minute at most.
    static func retryDelay(after failures: Int) -> Double {
        min(60, pow(2, Double(max(1, min(failures, 6)))))
    }
}
