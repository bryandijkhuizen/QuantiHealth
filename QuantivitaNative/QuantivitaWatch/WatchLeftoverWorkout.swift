import HealthKit
import SwiftUI

/// Quantivita no longer records workouts. One that an older version was still recording when this
/// one was installed keeps running in HealthKit: it is picked up here, so the user can save or
/// discard it.
///
/// Can go once every install has been updated past this version.
@MainActor
final class WatchLeftoverWorkout: NSObject, ObservableObject {
    @Published private(set) var session: HKWorkoutSession?
    @Published private(set) var isSaving = false
    @Published private(set) var error: String?
    private(set) var builder: HKLiveWorkoutBuilder?

    private let store = HKHealthStore()

    var title: String {
        switch session?.workoutConfiguration.activityType {
        case .running: "Run"
        case .traditionalStrengthTraining: "Strength"
        default: "Workout"
        }
    }

    func recoverIfNeeded() {
        guard session == nil else { return }
        store.recoverActiveWorkoutSession { recovered, _ in
            guard let recovered else { return }
            Task { @MainActor in
                // A mindful session measures through a workout session too, but is never saved as a workout.
                if recovered.workoutConfiguration.activityType == .mindAndBody {
                    QuantivitaWatchDelegate.mindManager.resume(recovered)
                } else if self.session == nil {
                    self.builder = recovered.associatedWorkoutBuilder()
                    recovered.delegate = self
                    self.session = recovered
                }
            }
        }
    }

    /// Ends the recording and saves it to Apple Health. After a failure it can be tried again.
    func save() async {
        guard let session, let builder, !isSaving else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        let end = session.endDate ?? .now
        // end() only works from .running or .stopped, not .paused.
        if session.state == .paused {
            session.resume()
            try? await Task.sleep(for: .milliseconds(300))
        }
        if session.state != .ended {
            session.stopActivity(with: end)
            session.end()
        }
        do {
            if builder.endDate == nil { try await builder.endCollection(at: end) }
            try await builder.addMetadata([
                HKMetadataKeyIndoorWorkout: session.workoutConfiguration.locationType != .outdoor,
                HKMetadataKeyWorkoutBrandName: "Quantivita",
            ])
            _ = try await builder.finishWorkout()
            clear()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func discard() {
        guard let session, let builder, !isSaving else { return }
        clear() // Before end(), so its .ended callback doesn't save the workout.
        session.stopActivity(with: .now)
        session.end()
        builder.discardWorkout()
    }

    private func clear() {
        session = nil
        builder = nil
        error = nil
    }
}

extension WatchLeftoverWorkout: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        // The system can end the session as well: save it then too.
        guard toState == .ended else { return }
        Task { @MainActor in await self.save() }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.error = error.localizedDescription }
    }
}

struct WatchLeftoverWorkoutView: View {
    @EnvironmentObject private var leftover: WatchLeftoverWorkout

    var body: some View {
        WatchLeftoverWorkoutContent(
            title: leftover.title, elapsed: { leftover.builder?.elapsedTime(at: $0) ?? 0 },
            isSaving: leftover.isSaving, error: leftover.error,
            save: { Task { await leftover.save() } }, discard: leftover.discard
        )
    }
}

struct WatchLeftoverWorkoutContent: View {
    let title: String
    let elapsed: (Date) -> TimeInterval
    let isSaving: Bool
    let error: String?
    let save: () -> Void
    let discard: () -> Void
    @State private var confirmDiscard = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: "4FE3C1"))
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Duration.seconds(elapsed(context.date)).formatted(.time(pattern: .hourMinuteSecond)))
                        .font(WatchFont.display(30)).foregroundStyle(Color.watchInk)
                }
                Text("Still recording from before the update. Quantivita no longer records workouts, so save this one when you're done.")
                    .font(.system(size: 12)).foregroundStyle(Color(hex: "A9B3C1"))
                    .fixedSize(horizontal: false, vertical: true)
                if let error {
                    Text(error).font(.system(size: 11)).foregroundStyle(Color.watchDanger).fixedSize(horizontal: false, vertical: true)
                }
                button(isSaving ? "Saving…" : "End and save", background: Color(hex: "4FE3C1"), foreground: .watchOnMint, action: save)
                button("Discard", background: Color(hex: "2D2327"), foreground: .watchDanger) { confirmDiscard = true }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .disabled(isSaving)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "0B0F14"))
        .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive, action: discard)
        }
    }

    private func button(_ title: String, background: Color, foreground: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44)
                .background(background, in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .foregroundStyle(foreground)
    }
}
