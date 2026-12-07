import SwiftUI

/// Column header for the ActiveWorkout set table.
struct RDSetTableHeader: View {
    var body: some View {
        HStack(spacing: RDSpacing.sm) {
            Text("SET").frame(width: 36, alignment: .leading)
            Text("PREVIOUS").frame(maxWidth: .infinity, alignment: .leading)
            Text("KG").frame(width: 64, alignment: .center)
            Text("REPS").frame(width: 56, alignment: .center)
            Text("RIR").frame(width: 52, alignment: .center)
        }
        .font(RDFont.micro())
        .tracking(0.4)
        .foregroundStyle(RDColor.muted)
    }
}

/// One logged set row in ActiveWorkout: no checkmarks, per the handoff spec.
struct RDSetRow: View {
    let index: Int
    let previous: String
    let kg: String
    let reps: String
    let rir: String

    var body: some View {
        VStack(spacing: 0) {
            RDRowDivider()
            HStack(spacing: RDSpacing.sm) {
                Text("\(index)")
                    .font(RDFont.bodyBold()).foregroundStyle(RDColor.mutedAlt)
                    .frame(width: 36, alignment: .leading)
                Text(previous)
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                valueBox(kg, width: 64)
                valueBox(reps, width: 56)
                valueBox(rir, width: 52, weight: .semibold, color: RDColor.mutedAlt, size: 15)
            }
            .padding(.vertical, RDSpacing.xs)
        }
    }

    private func valueBox(_ text: String, width: CGFloat, weight: Font.Weight = .bold, color: Color = RDColor.ink, size: CGFloat = 16) -> some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(color)
            .frame(width: width, height: 40)
            .background(RDColor.background)
            .clipShape(RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
    }
}
