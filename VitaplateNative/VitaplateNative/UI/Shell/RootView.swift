import SwiftUI

/// The frame of the app: one of four tabs with the tab bar fixed at the bottom,
/// and Log food as a sheet from the plus button.
struct RootView: View {
    @State private var tab: VPTab = .today
    @State private var showsLogFood = false

    var body: some View {
        Group {
            switch tab {
            case .today: TodayScreen()
            case .week: WeekScreen()
            case .foods: FoodsScreen()
            case .plan: PlanScreen()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VPColor.ground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VPTabBar(selection: $tab) { showsLogFood = true }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $showsLogFood) {
            LogFoodSheet()
                .presentationCornerRadius(VPRadius.sheet)
                .presentationBackground(VPColor.ground)
        }
    }
}

/// Title and scrolling content of a tab screen. The tab bar stays in place below it.
struct VPScreen<Content: View>: View {
    let title: String
    var caption: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VPSpacing.s) {
                VStack(alignment: .leading, spacing: 0) {
                    if let caption {
                        Text(caption).vpText(.bodyStrong, color: VPColor.inkMuted)
                    }
                    Text(title)
                        .vpText(.screenTitle)
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.horizontal, VPSpacing.xxs)
                .padding(.bottom, VPSpacing.xs)
                content
            }
            .padding(.horizontal, VPSize.screenMargin)
            .padding(.top, VPSpacing.m)
            .padding(.bottom, VPSpacing.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(VPColor.ground)
    }
}
