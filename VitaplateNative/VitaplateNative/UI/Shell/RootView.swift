import SwiftUI
import UIKit

/// The frame of the app: one of four tabs with the tab bar fixed at the bottom,
/// and Log food as a sheet from the plus button.
struct RootView: View {
    @State private var tab: VPTab = .today
    @State private var showsLogFood = false
    @State private var chrome = VPChrome()
    @State private var planSetup = false
    @AppStorage("VPWelcomeDone") private var welcomeDone = false
    @State private var welcomeForced = ProcessInfo.processInfo.arguments.contains("-VPWelcome")
    /// Welcome was already finished when the app started: someone who updates, not a first start.
    @State private var welcomedAtLaunch = UserDefaults.standard.bool(forKey: "VPWelcomeDone")
    @Environment(VitaplateHealthKitService.self) private var health: VitaplateHealthKitService?
    @Environment(VitaplateAccount.self) private var account: VitaplateAccount?

    /// The first start, or asked for with `-VPWelcome`. Example data goes straight to the app.
    private var showsWelcome: Bool {
        if welcomeForced { return true }
        #if DEBUG
        if SampleData.isRequested { return false }
        #endif
        return !welcomeDone
    }

    var body: some View {
        Group {
            if showsWelcome {
                WelcomeScreen(
                    onPlan: {
                        tab = .plan
                        planSetup = true
                        finishWelcome()
                    },
                    onLog: finishWelcome
                )
                .tint(VPColor.honeyText)
            } else {
                tabs
            }
        }
        .whatsNewSheet(isEligible: !showsWelcome, isReturningUser: welcomedAtLaunch)
    }

    private func finishWelcome() {
        welcomeDone = true
        welcomeForced = false
    }

    private var tabs: some View {
        Group {
            switch tab {
            case .today: TodayScreen()
            case .week: WeekScreen()
            case .foods: FoodsScreen()
            case .plan: PlanScreen(setup: $planSetup)
            }
        }
        .background {
            if let health, health.state == .connected { HealthSyncView(health: health) }
            if let account, account.isConnected { AccountSyncView(account: account) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VPColor.ground.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            // A pushed screen has its own button bar at the bottom, so the tab bar steps aside.
            if chrome.detailDepth == 0 {
                VPTabBar(selection: $tab) { showsLogFood = true }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $showsLogFood) {
            LogFoodSheet(day: .now, meal: nil)
        }
        .tint(VPColor.honeyText)
        .environment(chrome)
        .onChange(of: chrome.asksPlanSetup) { _, asked in
            guard asked else { return }
            chrome.asksPlanSetup = false
            tab = .plan
            planSetup = true
        }
    }
}

/// Lets a pushed screen tell the frame that the tab bar should make room.
@Observable
final class VPChrome {
    var detailDepth = 0
    /// Set by 'Set up my plan' on Today. The frame then opens Plan and its first steps.
    var asksPlanSetup = false
}

/// Title and scrolling content of a tab screen. The tab bar stays in place below it.
struct VPScreen<Accessory: View, Content: View>: View {
    let title: String
    var caption: String? = nil
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VPSpacing.s) {
                HStack(alignment: .center, spacing: VPSpacing.xs) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let caption {
                            Text(caption).vpText(.bodyStrong, color: VPColor.inkMuted)
                        }
                        Text(title)
                            .vpText(.screenTitle)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 0)
                    accessory
                }
                .padding(.horizontal, VPSpacing.xxs)
                .padding(.bottom, VPSpacing.xs)
                content
            }
            .padding(.horizontal, VPSize.screenMargin)
            .padding(.top, VPSpacing.m)
            // Room for the tab bar that floats over the end of the content.
            .padding(.bottom, VPSize.tabBarHeight + VPSpacing.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(VPColor.ground)
        .toolbar(.hidden, for: .navigationBar)
    }
}

extension VPScreen where Accessory == EmptyView {
    init(title: String, caption: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, caption: caption, accessory: { EmptyView() }, content: content)
    }
}

/// A screen that is pushed or shown as a sheet: inline title, scrolling content
/// and an optional bar with the main action fixed at the bottom.
struct VPDetailScreen<Content: View, Bar: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var bar: Bar
    @State private var keyboardIsUp = false
    @Environment(VPChrome.self) private var chrome: VPChrome?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VPSpacing.s) { content }
                .padding(.horizontal, VPSize.screenMargin)
                .padding(.top, VPSpacing.xs)
                .padding(.bottom, VPSpacing.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(VPColor.ground)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // While typing, the bar would sit on top of the fields. 'Done' brings it back.
            if !keyboardIsUp, Bar.self != EmptyView.self {
                VStack(spacing: 0) {
                    VPLine()
                    VStack(spacing: VPSpacing.xs) { bar }
                        .padding(.horizontal, VPSize.screenMargin)
                        .padding(.top, VPSpacing.s)
                        .padding(.bottom, VPSpacing.xs)
                }
                .background(VPColor.ground)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardIsUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardIsUp = false }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(VPColor.ground, for: .navigationBar)
        .onAppear { chrome?.detailDepth += 1 }
        .onDisappear { chrome?.detailDepth -= 1 }
    }
}
