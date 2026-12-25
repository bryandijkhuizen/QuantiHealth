import SwiftUI

extension EnvironmentValues {
    /// Width of the page content, so pages can drop to fewer columns in a narrow window.
    @Entry var pageWidth: CGFloat = 1156
}

/// The window: a fixed sidebar and the chosen page.
struct RootView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Group {
            if state.mode == .signedOut {
                SignInView()
            } else {
                HStack(spacing: 0) {
                    Sidebar()
                    Rectangle().fill(QV.line).frame(width: 1)
                    // Measured here, around the page, so the page itself can lay out for the width it gets.
                    GeometryReader { geometry in
                        content.frame(maxWidth: .infinity, maxHeight: .infinity)
                            .environment(\.pageWidth, geometry.size.width - 2 * QV.pageMargin)
                    }
                }
            }
        }
        .background(QV.bg)
        .ignoresSafeArea()
        .preferredColorScheme(state.appearance.scheme)
        .frame(minWidth: 1100, minHeight: 700)
        .onChange(of: state.sync?.refused) { state.handleRefused() }
    }

    @ViewBuilder private var content: some View {
        if let dashboard = state.dashboard {
            switch state.page {
            case .overview: OverviewPage(sample: dashboard)
            case .sport(.running): RunningPage(sample: dashboard)
            case .sport(.cycling): CyclingPage(sample: dashboard)
            case .sport(.strength): StrengthPage(sample: dashboard)
            case .sport(.skating): SkatingPage(sample: dashboard)
            case .sport(.swimming): SwimmingPage(sample: dashboard)
            case .workouts: WorkoutsPage(sample: dashboard)
            case .plan: PlanPage(sample: dashboard)
            case .body: BodyPage(sample: dashboard)
            case .heart: HeartPage(sample: dashboard)
            case .nutrition: NutritionPage(sample: dashboard)
            case .activity: ActivityPage(sample: dashboard)
            case .workout(let id): WorkoutPage(sample: dashboard, id: id)
            default: LaterPage(page: state.page)
            }
        } else {
            // Title, sidebar and period choice are there at once; the numbers follow.
            let sport: Sport? = if case .sport(let s) = state.page { s } else { nil }
            Page(title: state.page.title, sport: sport) {
                VStack(alignment: .leading, spacing: 6) {
                    if state.sync?.loading ?? true {
                        Text("Loading your training").font(QVFont.head(20)).foregroundStyle(QV.ink)
                        Text("Fetching the latest from the server.").font(QVFont.text()).foregroundStyle(QV.muted)
                    } else {
                        Text("The server could not be reached").font(QVFont.head(20)).foregroundStyle(QV.ink)
                        Text("Nothing is stored on this Mac yet. The app keeps trying and shows your training as soon as it connects.")
                            .font(QVFont.text()).foregroundStyle(QV.muted)
                    }
                }
                .card()
            }
        }
    }
}

struct Sidebar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 9) {
                Image("Logo").resizable().interpolation(.high).frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).accessibilityHidden(true)
                Text("Quantivita").font(QVFont.head(17)).foregroundStyle(QV.ink)
            }
            .padding(.horizontal, 8).padding(.top, 34).padding(.bottom, 14)

            item(.overview, "square.grid.2x2")
            item(.plan, "calendar")
            Text("Sports").labelStyle().padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4)
            ForEach(Sport.allCases) { sport in
                item(.sport(sport), sport.symbol)
            }
            Text("Log").labelStyle().padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4)
            item(.workouts, "list.bullet")
            Text("You").labelStyle().padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4)
            item(.activity, "flame")
            item(.heart, "heart")
            item(.nutrition, "fork.knife")
            item(.body, "figure")
            Spacer(minLength: 0)
            LivePill()
            SyncStatusButton()
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
        .frame(width: QV.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(QV.card)
    }

    private func item(_ page: AppState.Page, _ symbol: String) -> some View {
        // A run that is open belongs to Running.
        let showsRun = if case .workout = state.page { page == .sport(.running) } else { false }
        return SidebarItem(title: page.title, symbol: symbol, active: state.page == page || showsRun) { state.go(page) }
    }
}

private struct SidebarItem: View {
    var title: String
    var symbol: String
    var active: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15)).frame(width: 22)
                Text(title).font(QVFont.text(14, .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(active ? QV.mint : hover ? QV.ink : QV.muted)
            .padding(.horizontal, 8).frame(minHeight: 34)
            .background(active || hover ? QV.raised : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// A page: the title stays put, the rest scrolls. An insight link scrolls to its chart.
struct Page<Content: View>: View {
    @Environment(AppState.self) private var state
    var title: String
    var sport: Sport?
    var controls = true
    var compare = true
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: title, sport: sport, controls: controls, compare: compare)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: QV.gap) {
                        if let since = state.dashboard?.staleSince { StaleBanner(since: since) }
                        content
                    }
                        .padding(.top, 6)
                        .padding(.horizontal, QV.pageMargin).padding(.bottom, QV.pageMargin)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .onChange(of: state.scrollTarget, initial: true) { _, target in
                    guard let target else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        // A window that is not on screen does not run the animation, so a snapshot scrolls at once.
                        if UserDefaults.standard.string(forKey: "snapshot") != nil { proxy.scrollTo(target, anchor: .top) }
                        else { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .top) } }
                        state.scrollTarget = nil
                    }
                }
            }
        }
        .padding(.top, 16)
    }
}

/// Pages that come in a later step of the build.
struct LaterPage: View {
    var page: AppState.Page

    var body: some View {
        let sport: Sport? = if case .sport(let s) = page { s } else { nil }
        Page(title: page.title, sport: sport, controls: false) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Not built yet").font(QVFont.head(20)).foregroundStyle(QV.ink)
                Text("This page follows in a later step.").font(QVFont.text()).foregroundStyle(QV.muted)
            }
            .card()
        }
    }
}

/// Shown on top of every page when the iPhone has sent nothing for days.
struct StaleBanner: View {
    @Environment(AppState.self) private var state
    var since: Date

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 18)).foregroundStyle(QV.warn).padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(SyncLine.staleTitle(since)).font(QVFont.head(20)).foregroundStyle(QV.ink).accessibilityAddTraits(.isHeader)
                Text("Workouts after that are missing here, so totals, insights and this week's plan may be incomplete. Open Quantivita on your iPhone to send them.")
                    .font(QVFont.text()).foregroundStyle(QV.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            QuietButton(title: "See sources") { state.showSources = true }
        }
        .card()
        .id("note")
    }
}
