import Foundation
import WidgetKit

/// What the Home screen and the Body Battery widget show, relayed from the iPhone.
@MainActor
final class WatchHomeModel: ObservableObject {
    @Published private(set) var snapshot = WatchSessionSnapshot()

    init() {
        WorkoutLinkMessenger.shared.onContextChanged = { [weak self] context in
            guard let decoded = WatchSessionSnapshot.decode(from: context) else { return }
            Task { @MainActor in
                self?.snapshot = decoded
                self?.syncWidgetState()
            }
        }
    }

    /// The widget runs in its own process and can't read `snapshot`, so it gets a copy through the
    /// App Group. It only refreshes when a Body Battery value changed.
    private func syncWidgetState() {
        guard let percent = snapshot.bodyBatteryPercent else { return }
        let next = BodyBatterySharedState(bodyBatteryPercent: percent, tip: snapshot.bodyBatteryTip ?? "")
        guard BodyBatterySharedState.load() != next else { return }
        next.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
