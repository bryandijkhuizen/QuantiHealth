import SwiftUI

enum VPTab: CaseIterable, Hashable {
    case today, week, foods, plan

    var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .week: String(localized: "Week")
        case .foods: String(localized: "Foods")
        case .plan: String(localized: "Plan")
        }
    }

    var systemImage: String {
        switch self {
        case .today: "target"
        case .week: "chart.bar"
        case .foods: "fork.knife"
        case .plan: "slider.horizontal.3"
        }
    }
}

/// Today, Week, Foods and Plan, with the round plus button in the middle.
/// The plus opens Log food as a sheet and is not a tab itself.
struct VPTabBar: View {
    @Binding var selection: VPTab
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            tabButton(.today)
            tabButton(.week)
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(VPColor.onHoney)
                    .frame(width: 52, height: 52)
                    .background(VPColor.honey, in: Circle())
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Log food"))
            tabButton(.foods)
            tabButton(.plan)
        }
        .padding(.horizontal, VPSpacing.xs)
        .frame(height: VPSize.tabBarHeight)
        .background(VPColor.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(VPColor.line, lineWidth: 1))
        .padding(.horizontal, VPSize.screenMargin)
        .padding(.bottom, VPSpacing.xxs)
        // The bar has a fixed height, so its labels stop growing at a size that still fits.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func tabButton(_ tab: VPTab) -> some View {
        let isSelected = selection == tab
        return Button { selection = tab } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 20, weight: .medium))
                    .frame(height: 24)
                Text(tab.title)
                    .font(VPTextStyle.tab.font)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? VPColor.honeyText : VPColor.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}
