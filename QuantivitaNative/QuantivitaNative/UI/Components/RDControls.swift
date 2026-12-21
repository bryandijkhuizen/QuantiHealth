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
                        .background(selection == option.value ? RDColor.surfaceRaised : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RDColor.background)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous).strokeBorder(RDColor.line, lineWidth: 1))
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
                        .foregroundStyle(mode == candidate ? RDColor.ink : RDColor.muted)
                        .background(mode == candidate ? RDColor.surfaceRaised : .clear)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RDColor.surface)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(RDColor.line, lineWidth: 1))
    }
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
                Text("−").font(RDFont.sized(20)).foregroundStyle(RDColor.primaryText).frame(width: 36, height: 44)
            }
            .accessibilityLabel("Decrease \(label)")
            Spacer(minLength: 0)
            Text(value).font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Spacer(minLength: 0)
            Button(action: onIncrement) {
                Text("+").font(RDFont.sized(20)).foregroundStyle(RDColor.primaryText).frame(width: 36, height: 44)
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
                .foregroundStyle(selected ? RDColor.onPrimary : RDColor.ink)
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
                .foregroundStyle(selected ? RDColor.background : RDColor.ink)
                .background(selected ? RDColor.ink : RDColor.surface)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The sticky header pinned above every top-level tab's content via
/// `.safeAreaInset(edge: .top, spacing: 0)` on the mode's NavigationStack — never inside
/// scrollable content, so unlike the old per-screen custom titles it can't end up rendered
/// behind the mode toggle or scrolled out of view. Row 1 is the shared Health/Training
/// toggle; row 2 is the current tab's title plus up to two 44×44pt action buttons.
struct RDAppHeader<Actions: View>: View {
    @Binding var mode: RDMode
    let title: String
    var showDivider = false
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            RDModeToggle(mode: $mode)
                .padding(.top, RDSpacing.xs)
                .padding(.bottom, RDSpacing.sm)
                .frame(maxWidth: .infinity)
            HStack(spacing: RDSpacing.sm) {
                Text(title).font(RDFont.sized(22, .bold)).foregroundStyle(RDColor.ink)
                Spacer()
                actions()
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.bottom, RDSpacing.sm)
        }
        .background(RDColor.hudPanel).background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Divider().opacity(showDivider ? 1 : 0)
        }
    }
}

/// A round 44×44pt header action button — e.g. the "Log workout" + button on Training's
/// Today/Plans/Log headers.
struct RDHeaderActionButton: View {
    let systemImage: String
    let accessibilityLabel: String
    var isLoading = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(RDColor.primary)
                if isLoading {
                    ProgressView().tint(RDColor.onPrimary)
                } else {
                    Image(systemName: systemImage).font(RDFont.sized(17, .bold)).foregroundStyle(RDColor.onPrimary)
                }
            }
            .frame(width: 44, height: 44)
        }
        .disabled(isLoading)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// Reports how far a ScrollView's content has scrolled, so an ancestor (the tabs container)
/// can show the sticky header's bottom hairline only once the user has actually scrolled —
/// pair with `.coordinateSpace(name: "rdScroll")` on the enclosing ScrollView.
struct RDScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

extension View {
    func rdReportScrollOffset() -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: RDScrollOffsetKey.self, value: geo.frame(in: .named("rdScroll")).minY)
        })
    }
}
