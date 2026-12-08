import SwiftUI

/// Stand-in for a tab that isn't part of the 12-screen redesign (DESIGN_HANDOFF.md only
/// covers the workout log and training flows) or hasn't been built yet in this phase.
/// Built fresh — never the old screen it stands in for, per the redesign's own rule.
struct RDPlaceholderScreen: View {
    let title: String
    var message: String = "Not part of this redesign yet."

    var body: some View {
        VStack(spacing: RDSpacing.sm) {
            Spacer()
            Text(title).font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking()
            Text(message)
                .font(RDFont.body())
                .foregroundStyle(RDColor.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RDColor.background)
    }
}
