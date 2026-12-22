import Foundation
import VitaskateKit

/// Een bewaarde sessie alsnog in Apple Gezondheid zetten.
@MainActor
enum HealthRetry {
    static func isOpen(_ url: URL) -> Bool {
        guard url.lastPathComponent != SessionStore.active?.lastPathComponent,
              let h = try? RecordingFile.readHeader(url) else { return false }
        return HealthState.mayWrite(state: SessionStore.health(h.id), source: h.source, thisDevice: SessionRecorder.source)
    }

    static func save(_ url: URL) async throws {
        guard isOpen(url) else { return }
        let plan = try await Task.detached {
            let r = try RecordingFile.read(url)
            return (r.header.id, WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration))
        }.value
        do {
            try await WorkoutSaver.requestAccess()
            try await WorkoutSaver.saveAgain(plan.1)
            SessionStore.setHealth(.saved, for: plan.0)
            #if os(watchOS)
            // De iPhone heeft de meting al en de training staat er nu: dan mag de kopie weg.
            if WatchLink.isAcknowledged(url) { try? SessionStore.delete(url) }
            #endif
        } catch {
            SessionStore.setHealth(.failed, for: plan.0)
            throw error
        }
    }
}
