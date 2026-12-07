import SwiftUI

/// The "You" tab placeholder — also the escape hatch back to the current app. Without
/// this, flipping Settings > Developer > "Use redesigned UI" on would strand the tester:
/// the real Settings screen (where that toggle lives) is old UI, and the new shell can't
/// reuse it, so the new shell needs its own way back off.
struct RDYouPlaceholder: View {
    @AppStorage("useRedesignUI") private var useRedesignUI = true

    var body: some View {
        VStack(spacing: RDSpacing.lg) {
            Spacer()
            Text("You").font(RDFont.title()).rdTightTracking()
            Text("Not part of this redesign yet.")
                .font(RDFont.body())
                .foregroundStyle(RDColor.muted)
            RDButton(title: "Switch back to current app", style: .outline, size: .medium, fillWidth: false) {
                useRedesignUI = false
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RDColor.background)
    }
}
