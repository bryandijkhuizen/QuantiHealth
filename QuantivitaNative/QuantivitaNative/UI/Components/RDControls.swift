import SwiftUI

/// Generic pill segmented control ("Both / Left / Right" in SetEntry).
struct RDSegmentedControl<T: Hashable>: View {
    let options: [(value: T, title: String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.value) { option in
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(RDFont.bodyBold())
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .foregroundStyle(selection == option.value ? RDColor.ink : RDColor.muted)
                        .background(selection == option.value ? RDColor.surface : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .shadow(color: .black.opacity(selection == option.value ? 0.12 : 0), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RDColor.background)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
    }
}

/// The Health/Training switcher pinned above both tab sets (Main, TrainingToday).
enum RDMode: String, CaseIterable { case health = "Health", training = "Training" }

struct RDModeToggle: View {
    @Binding var mode: RDMode

    var body: some View {
        HStack(spacing: 4) {
            ForEach(RDMode.allCases, id: \.self) { candidate in
                Button { mode = candidate } label: {
                    Text(candidate.rawValue)
                        .font(RDFont.bodyBold())
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .foregroundStyle(mode == candidate ? .white : RDColor.muted)
                        .background(mode == candidate ? color(for: candidate) : .clear)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RDColor.surface)
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
    }

    private func color(for mode: RDMode) -> Color { mode == .health ? RDColor.health : RDColor.training }
}

/// −/+ pill used for kg and reps in SetEntry.
struct RDStepper: View {
    let value: String
    var label: String = "value"
    let onDecrement: () -> Void
    let onIncrement: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onDecrement) {
                Text("−").font(.system(size: 20)).foregroundStyle(RDColor.primary).frame(width: 36, height: 44)
            }
            .accessibilityLabel("Decrease \(label)")
            Spacer(minLength: 0)
            Text(value).font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Spacer(minLength: 0)
            Button(action: onIncrement) {
                Text("+").font(.system(size: 20)).foregroundStyle(RDColor.primary).frame(width: 36, height: 44)
            }
            .accessibilityLabel("Increase \(label)")
        }
        .frame(height: 44)
        .background(RDColor.background)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
    }
}

/// A single equal-width choice button (RIR picker: 0 / 1 / 2 / 3 / 4+).
struct RDChoiceChip: View {
    let title: String
    let selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(RDFont.bodyBold())
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .foregroundStyle(selected ? .white : RDColor.ink)
                .background(selected ? RDColor.primary : RDColor.background)
                .clipShape(RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Pill filter chip (All / Chest / Back / … row in AddExercise).
struct RDFilterChip: View {
    let title: String
    let selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(RDFont.captionBold())
                .padding(.horizontal, 14)
                .frame(height: 34)
                .foregroundStyle(selected ? .white : RDColor.ink)
                .background(selected ? RDColor.ink : RDColor.surface)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
