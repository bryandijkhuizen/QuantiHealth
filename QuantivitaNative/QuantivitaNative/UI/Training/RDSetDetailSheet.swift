import SwiftUI

/// Sheet for adding a new set or editing an existing one's full details — weight, reps,
/// RIR, side, warm-up — all filled in at once instead of appending a copied row and nudging
/// it afterward. Shared by ActiveWorkout's set table and SetEntry's first-set flow.
struct RDSetDetailSheet: View {
    let isEditing: Bool
    @State var weightKg: Double
    @State var reps: Int
    @State var rir: Double?
    @State var side: Int // 0 both, 1 left, 2 right
    @State var isWarmup: Bool
    let onSave: (Double, Int, Double?, String?, Bool) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RDSpacing.lg) {
                    HStack(spacing: RDSpacing.md) {
                        numberField(title: "KG", value: Binding(get: { weightKg }, set: { weightKg = safeWeightKg($0) }))
                        numberField(title: "REPS", value: Binding(get: { Double(reps) }, set: { reps = safeRepsCount($0) }))
                    }

                    VStack(alignment: .leading, spacing: RDSpacing.sm) {
                        Text("Reps in reserve").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        HStack(spacing: RDSpacing.sm) { ForEach(0...4, id: \.self) { rirButton($0) } }
                    }

                    VStack(alignment: .leading, spacing: RDSpacing.sm) {
                        Text("Side").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        RDSegmentedControl(options: [(value: 0, title: "Both"), (value: 1, title: "Left"), (value: 2, title: "Right")], selection: $side)
                    }

                    Toggle("Warm-up set", isOn: $isWarmup)
                        .font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        .tint(RDColor.primary)
                        .padding(.horizontal, RDSpacing.md).frame(height: 52)
                        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))

                    RDButton(title: isEditing ? "Save" : "Add set", style: .primary, size: .large) {
                        onSave(weightKg, reps, rir, side == 0 ? nil : (side == 1 ? "left" : "right"), isWarmup)
                        dismiss()
                    }
                    .disabled(reps <= 0)
                }
                .padding(RDSpacing.lg)
            }
            .background(RDColor.background)
            .navigationTitle(isEditing ? "Edit set" : "Add set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func numberField(title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .bold)).foregroundStyle(RDColor.muted)
            TextField("0", value: value, format: .number)
                .keyboardType(.decimalPad)
                .font(.system(size: 26, weight: .heavy)).foregroundStyle(RDColor.ink)
                .padding(.horizontal, RDSpacing.md).frame(height: 56)
                .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }

    private func rirButton(_ value: Int) -> some View {
        let isOn = rir == Double(value) || (value == 4 && (rir ?? -1) >= 4)
        return Button {
            rir = isOn ? nil : Double(value)
        } label: {
            Text(value == 4 ? "4+" : "\(value)")
                .font(.system(size: 15, weight: isOn ? .bold : .semibold))
                .frame(maxWidth: .infinity).frame(height: 40)
        }
        .foregroundStyle(isOn ? .white : RDColor.ink)
        .background(isOn ? RDColor.primary : RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
    }
}
