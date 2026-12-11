import Foundation

/// Maps the check-in's 7-point scale position (0 = Very unpleasant ... 6 = Very pleasant) to
/// the -1...1 valence HKStateOfMind expects (docs/design/mind/PROMPT.md §5). Linear and
/// symmetric: position 3 (Neutral) is exactly 0.
enum MindValenceMapper {
    static let scaleCount = MindCheckIn.scaleLabels.count

    static func valence(forScalePosition position: Int) -> Double {
        let clamped = max(0, min(scaleCount - 1, position))
        return -1.0 + (2.0 * Double(clamped) / Double(scaleCount - 1))
    }
}

/// Minimum-duration and save/discard rules shared by the iPhone (no-watch path) and the Watch
/// (mindfulSession save) when a session ends early (docs/design/mind/PROMPT.md §4 "Voortijdig
/// stoppen").
enum MindSessionRules {
    static let minimumDurationSeconds: TimeInterval = 60

    static func shouldSave(elapsedSeconds: TimeInterval) -> Bool {
        elapsedSeconds >= minimumDurationSeconds
    }
}
