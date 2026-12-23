import AuthenticationServices
import SwiftData
import SwiftUI

/// Keeps the server in step with this iPhone while an account is connected. Shows nothing.
struct AccountSyncView: View {
    let account: VitaplateAccount
    @Query private var entries: [LogEntry]
    @Query private var plans: [Plan]
    @Query private var profiles: [Profile]
    @Environment(\.scenePhase) private var phase
    @Environment(\.modelContext) private var context

    private struct ProfileStamp: Equatable {
        var outgoing: [String: OutgoingField]?
        var accountId: String?
        var tick = 0
    }

    private struct LiveStamp: Equatable {
        var isActive: Bool
        var accountId: String?
    }

    private struct Stamp: Equatable {
        var days: [String: String]
        var plan: RemotePlan?
        var floor: Double?
        var accountId: String?
        var tick = 0
    }

    var body: some View {
        let today = Calendar.current.startOfDay(for: .now)
        let byDay = Dictionary(grouping: entries) { SyncRule.dayKey($0.day) }.mapValues { $0.map(SyncEntry.init) }
        let plan = plans.plan(for: today).map { RemotePlan($0.settings) }
        let floor = profiles.first?.facts.planFloor(in: Calendar.current.component(.year, from: today))
        let stamp = Stamp(days: byDay.mapValues(SyncRule.fingerprint), plan: plan, floor: floor, accountId: account.session?.accountId, tick: account.foodTick)
        return Color.clear
            .task(id: stamp) { await account.sync(days: byDay, plan: plan, floor: floor) }
            .task(id: ProfileStamp(outgoing: profiles.first.map { ProfileShareRule.outgoing($0.shareable) }, accountId: account.session?.accountId, tick: account.profileTick)) {
                await shareProfile()
            }
            // One open connection while the app is in front; the server says when something changed.
            .task(id: LiveStamp(isActive: phase == .active, accountId: account.session?.accountId)) {
                if phase == .active { await account.listen() }
            }
            .onChange(of: phase) {
                // Coming back to the app is when a new proposal may be waiting, or a newer weight from another app.
                if phase == .active {
                    Task {
                        await account.sync(days: byDay, plan: plan, floor: floor)
                        await shareProfile()
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

extension AccountSyncView {
    /// Shares what was typed in About you and takes over what is newer in another Vita app.
    private func shareProfile() async {
        let year = Calendar.current.component(.year, from: .now)
        guard let next = await account.share(profiles.first?.shareable, year: year), let profile = profiles.first else { return }
        profile.shareable = next
        try? context.save()
    }
}

/// The account on the Plan screen: connect with Apple, or see that it is connected and disconnect.
struct AccountCard: View {
    @Environment(VitaplateAccount.self) private var account: VitaplateAccount?
    @Environment(\.colorScheme) private var colorScheme
    @State private var asksDisconnect = false

    var body: some View {
        if let account {
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Your assistant")).vpText(.bodyStrong)
                        Text(account.isConnected
                            ? String(localized: "Connected. Your plan and what you log are sent to your Quantivita account.")
                            : String(localized: "Connect to let an assistant you linked to Quantivita read what you log and propose a plan. You decide whether to use it."))
                            .vpText(.small, color: VPColor.inkMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    if let problem = account.problem {
                        Text(problem).vpText(.small, color: VPColor.inkMuted)
                    }
                    if account.isConnected {
                        if let lastSync = account.lastSync {
                            Text(String(localized: "Last sent \(lastSync.formatted(.relative(presentation: .named)))"))
                                .vpText(.small, color: VPColor.inkMuted)
                        }
                        Button(String(localized: "Disconnect")) { asksDisconnect = true }
                            .buttonStyle(.vpSecondaryCompact)
                            .disabled(account.isBusy)
                    } else {
                        SignInWithAppleButton(.signIn) { account.prepare($0) } onCompletion: { result in
                            Task { await account.finish(result) }
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        .frame(height: VPSize.touchMin + 4)
                        .clipShape(RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
                        .disabled(account.isBusy)
                        // The button draws itself; a new style needs a new button.
                        .id(colorScheme)
                    }
                }
            }
            .confirmationDialog(
                String(localized: "Disconnect and remove your data from the server?"),
                isPresented: $asksDisconnect, titleVisibility: .visible
            ) {
                Button(String(localized: "Disconnect and remove"), role: .destructive) { Task { await account.disconnect() } }
                Button(String(localized: "Cancel"), role: .cancel) {}
            } message: {
                Text(String(localized: "Your plan and what you logged are removed from the server. Everything on this iPhone stays."))
            }
        }
    }
}

/// A plan an assistant proposed, with what it would change. Nothing changes until 'Use this plan'.
struct ProposalCard: View {
    let proposal: PlanProposal
    let current: PlanSettings?
    let floor: Double
    let isBusy: Bool
    let accept: () -> Void
    let dismiss: () -> Void

    var body: some View {
        let settings = proposal.plan.settings
        let fits = SyncRule.canAccept(proposal, floor: floor)
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.m) {
                VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                    Text(String(localized: "A plan was proposed")).vpText(.cardTitle)
                    if !proposal.reason.isEmpty {
                        Text(proposal.reason).vpText(.body, color: VPColor.inkMuted)
                    }
                }
                VStack(spacing: VPSpacing.xs) {
                    row(String(localized: "Maximum on rest days"), vpKcal(settings.restDayMaximum), was: current.map { vpKcal($0.restDayMaximum) })
                    row(String(localized: "Extra on training days"), vpKcal(settings.trainingExtra), was: current.map { vpKcal($0.trainingExtra) })
                    row(String(localized: "Training days"), days(settings), was: current.map(days))
                    row(String(localized: "Protein"), grams(settings.proteinGrams), was: current.map { grams($0.proteinGrams) })
                    row(String(localized: "Fat"), grams(settings.fatGrams), was: current.map { grams($0.fatGrams) })
                }
                Text(fits
                    ? String(localized: "This is an estimate, not medical advice. It counts from today if you use it.")
                    : String(localized: "This plan is below the \(DisplayFormat.whole(floor)) kcal your body uses at rest, so it cannot be used."))
                    .vpText(.small, color: VPColor.inkMuted)
                VStack(spacing: VPSpacing.xs) {
                    if fits {
                        Button(String(localized: "Use this plan"), action: accept).buttonStyle(.vpPrimary)
                    }
                    Button(String(localized: "Not now"), action: dismiss).buttonStyle(.vpSecondary)
                }
                .disabled(isBusy)
            }
        }
    }

    private func grams(_ value: Double) -> String { "\(DisplayFormat.whole(value)) g" }

    private func days(_ settings: PlanSettings) -> String {
        let names = Weekday.allCases.filter(settings.trainingDays.contains).map(\.shortName)
        return names.isEmpty ? String(localized: "None") : names.joined(separator: " ")
    }

    private func row(_ title: String, _ value: String, was: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).vpText(.small, color: VPColor.inkMuted)
            Spacer(minLength: VPSpacing.xs)
            VStack(alignment: .trailing, spacing: 0) {
                Text(value).vpText(.bodyStrong)
                if let was, was != value {
                    Text(String(localized: "now \(was)")).vpText(.small, color: VPColor.inkMuted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
