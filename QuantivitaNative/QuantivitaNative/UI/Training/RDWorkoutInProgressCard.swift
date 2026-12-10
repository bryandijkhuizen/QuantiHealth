import SwiftUI

/// Training › Today's "workout in progress" card (scherm 26 of the resume-workout
/// redesign) — shown instead of Start workout/Repeat last/From sequence while a workout
/// is active, since only one workout can be in progress at a time. Uses RDColor.primary/
/// RDRadius.card rather than the mockup's literal indigo/#3F4FD1 and 24pt radius: this app's
/// accent is a dynamic, user-chosen color (see RDTheme.swift), and every other screen already
/// themes itself off RDColor.primary rather than a hardcoded hex, so this card follows suit.
struct RDWorkoutInProgressCard: View {
    let summary: ActiveWorkoutSession.WorkoutResumeSummary
    var onResume: () -> Void
    var onFinishNow: () -> Void
    var onDiscard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RDSpacing.lg) {
            HStack(spacing: RDSpacing.sm) {
                Circle().fill(Color.white.opacity(0.85)).frame(width: 8, height: 8)
                Text("WORKOUT IN PROGRESS")
                    .font(RDFont.micro())
                    .tracking(0.6)
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text("Started \(summary.startedAt, style: .time)")
                    .font(RDFont.caption())
                    .foregroundStyle(.white.opacity(0.75))
            }

            VStack(alignment: .leading, spacing: RDSpacing.xs) {
                Text(summary.title)
                    .font(RDFont.cardTitle())
                    .foregroundStyle(.white)
                HStack(spacing: RDSpacing.sm) {
                    Text("\(summary.exerciseCount) exercises · \(summary.setCount) sets logged")
                        .font(RDFont.body())
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(elapsedText)
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                }
            }

            if let lastSetDescription = summary.lastSetDescription {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last set")
                        .font(RDFont.caption())
                        .foregroundStyle(.white.opacity(0.7))
                    Text(lastSetDescription)
                        .font(RDFont.bodyBold())
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(RDSpacing.md)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            Button(action: onResume) {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                    Text("Resume workout")
                }
                .font(RDFont.headline())
                .foregroundStyle(RDColor.primary)
                .frame(maxWidth: .infinity)
                .frame(height: RDMetrics.primaryButtonHeight)
                .background(.white, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(spacing: RDSpacing.sm) {
                translucentButton("Finish now", action: onFinishNow)
                translucentButton("Discard…", action: onDiscard)
            }

            HStack(spacing: RDSpacing.xs) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.white.opacity(0.7))
                Text("Starting another workout is off while this one runs.")
                    .font(RDFont.caption())
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(RDSpacing.xl)
        .background(RDColor.primary, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
    }

    private var elapsedText: String {
        let minutes = ActiveWorkoutSession.elapsedSeconds(startedAt: summary.startedAt) / 60
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    private func translucentButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(RDFont.bodyBold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: RDMetrics.compactButtonHeight)
                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
