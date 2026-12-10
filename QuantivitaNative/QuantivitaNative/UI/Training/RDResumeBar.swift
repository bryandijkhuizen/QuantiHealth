import SwiftUI

/// Floating "workout in progress" bar (scherm 27 of the resume-workout redesign), shown
/// directly above the tab bar on every tab except Training › Today (which shows
/// RDWorkoutInProgressCard instead) and the active workout itself. Uses RDColor.primary/
/// RDRadius.card rather than the mockup's literal indigo/#3F4FD1 and 18pt radius, for the
/// same reason as RDWorkoutInProgressCard — this app themes off the user's chosen accent.
struct RDResumeBar: View {
    let summary: ActiveWorkoutSession.WorkoutResumeSummary
    var onResume: () -> Void

    var body: some View {
        Button(action: onResume) {
            HStack(spacing: RDSpacing.md) {
                Circle().fill(Color.white.opacity(0.85)).frame(width: 8, height: 8)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(summary.title) in progress")
                        .font(RDFont.bodyBold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(RDFont.caption())
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                }
                .accessibilityHidden(true)

                Spacer(minLength: RDSpacing.sm)

                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(elapsedText)
                        .font(RDFont.bodyBold())
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                .accessibilityHidden(true)

                Text("Resume")
                    .font(RDFont.bodyBold())
                    .foregroundStyle(RDColor.primary)
                    .padding(.horizontal, RDSpacing.lg)
                    .frame(height: RDMetrics.compactButtonHeight)
                    .background(.white, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, RDSpacing.lg)
            .frame(height: 60)
            .background(RDColor.primary, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, RDSpacing.lg)
        // One combined label, not a running commentary: the per-second elapsed-time Text
        // above is hidden from accessibility (ticking it would re-announce every second),
        // and this explicit label rounds the elapsed time to whole minutes instead.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Resume workout in progress: \(summary.title), \(elapsedMinutesText)")
        .accessibilityAddTraits(.isButton)
    }

    private var subtitle: String {
        if let lastSetDescription = summary.lastSetDescription {
            return "\(summary.setCount) sets · last: \(lastSetDescription)"
        }
        return "\(summary.setCount) sets logged"
    }

    private var elapsedText: String {
        let minutes = ActiveWorkoutSession.elapsedSeconds(startedAt: summary.startedAt) / 60
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    private var elapsedMinutesText: String {
        let minutes = ActiveWorkoutSession.elapsedSeconds(startedAt: summary.startedAt) / 60
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}
