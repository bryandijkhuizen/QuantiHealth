import SwiftUI

/// Progressa's dark colours on the black of the watch.
enum WatchColor {
    static let accent = color(0xAFA3F3), onAccent = color(0x0B0F14), surface = color(0x1A222D)
    static let ink = color(0xF4F6F8), muted = color(0xA9B3C1)
    static let heart = color(0xFF8A8A), warning = color(0xFFB27A), success = color(0x5EE08A), danger = color(0xFF9C9C)

    private static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension Font {
    /// Space Grotesk for titles and numbers, as on the phone.
    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .title2) -> Font {
        .custom("Space Grotesk", size: size, relativeTo: style).weight(.semibold).monospacedDigit()
    }
}

struct WatchPrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(WatchColor.onAccent).frame(maxWidth: .infinity, minHeight: 44)
            .background(WatchColor.accent, in: Capsule()).opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
    }
}

struct WatchSecondaryButton: ButtonStyle {
    var color = WatchColor.ink
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(color).frame(maxWidth: .infinity, minHeight: 44)
            .background(WatchColor.surface, in: Capsule()).opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
    }
}

/// A value with its unit, such as "128 bpm".
struct WatchMetric: View {
    let value: String
    let unit: String
    var systemImage: String?
    var color = WatchColor.ink
    var size: CGFloat = 20

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if let systemImage { Image(systemName: systemImage).font(.caption2).foregroundStyle(color).accessibilityHidden(true) }
            Text(value).font(.display(size)).foregroundStyle(color)
            Text(unit).font(.caption2).foregroundStyle(WatchColor.muted)
        }
        .lineLimit(1).minimumScaleFactor(0.7).accessibilityElement(children: .combine)
    }
}

enum WatchText {
    static func heartRate(_ live: WatchLive?) -> String { live?.heartRate.map { "\(Int($0.rounded()))" } ?? "––" }
    static func energy(_ kcal: Double?) -> String { kcal.map { "\(Int($0.rounded()))" } ?? "––" }
    static func distance(_ meters: Double?) -> String { String(format: "%.2f", (meters ?? 0) / 1_000) }

    /// Minutes per kilometre on foot, km/h on the bike.
    static func speed(_ activity: WatchActivity, meters: Double?, seconds: TimeInterval) -> (value: String, unit: String) {
        guard let meters, meters >= 50, seconds > 0 else { return ("––", activity == .ride ? "km/h" : "/km") }
        if activity == .ride { return (String(format: "%.1f", meters / seconds * 3.6), "km/h") }
        return (OutdoorTrack.timeText(seconds / (meters / 1_000)), "/km")
    }

    static func set(_ values: SetValues, _ rules: SetFieldRules) -> String {
        let reps = values.reps.map(String.init) ?? "–"
        guard let kg = values.weightKg, kg > 0 else { return "\(reps) reps" }
        return "\(rules.format(rules.display(kg: kg))) \(rules.weightUnit) × \(reps)"
    }
}
