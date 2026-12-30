import StoreKit
import SwiftUI

// MARK: Behind Pro

/// Shows `content` with Pro, and otherwise a card that says what is behind it.
struct ProGate<Content: View>: View {
    let feature: ProFeature
    @ViewBuilder var content: Content
    @EnvironmentObject private var pro: SubscriptionModel

    var body: some View {
        switch pro.access {
        case .pro: content
        case .free: ProLockedCard(feature: feature)
        case .checking: AnalysisNotice(kind: .loading("Checking your subscription…"))
        }
    }
}

struct ProLockedCard: View {
    let feature: ProFeature
    @State private var showingPro = false
    @Environment(\.pgAccent) private var accent

    var body: some View {
        PGCard {
            HStack(alignment: .firstTextBaseline, spacing: PGSpacing.sm) {
                Text(feature.title).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                Spacer(minLength: 0)
                Label("Pro", systemImage: "lock.fill").font(PGFont.micro()).foregroundStyle(accent.text)
            }
            Text(feature.text).font(PGFont.caption()).foregroundStyle(PGColor.muted)
            Button("See Progressa Pro") { showingPro = true }
                .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
        }
        .sheet(isPresented: $showingPro) { ProSheet() }
    }
}

/// The Pro screen on top of another one.
struct ProSheet: View {
    var period = ProPeriod.yearly
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ProView(chosen: period).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .environment(\.pgTabBarInset, 0)
    }
}

/// Opens the Pro screen for someone who tapped a subscription on the App Store page.
struct AskedForPro: ViewModifier {
    @EnvironmentObject private var pro: SubscriptionModel
    func body(content: Content) -> some View { content.sheet(item: $pro.askedFor) { ProSheet(period: $0) } }
}

// MARK: Pro screen

/// What Pro is and costs, or for someone who has it, how it stands.
struct ProView: View {
    @EnvironmentObject private var pro: SubscriptionModel
    @Environment(\.pgAccent) private var accent
    @State var chosen = ProPeriod.yearly
    @State private var managing = false

    private var product: ProProduct? { pro.products.first { $0.period == chosen } ?? pro.products.first }

    var body: some View {
        AnalysisPage(title: "Progressa Pro") {
            VStack(alignment: .leading, spacing: PGSpacing.sm) {
                Text(pro.isPro ? "You have Pro" : "See what works in your training").font(PGFont.title()).foregroundStyle(PGColor.ink)
                Text(pro.isPro ? ProStatus.text(pro) : "Logging, your watch, routines, plans, goals, records and measurements stay free.")
                    .font(PGFont.body()).foregroundStyle(PGColor.muted)
            }
            .padding(.vertical, PGSpacing.sm)
            if pro.isWaitingForApproval, !pro.isPro {
                PGBanner(title: "Waiting for approval", message: "Pro starts by itself once your purchase is approved. You can close this screen.", systemImage: "hourglass")
            }
            features
            if pro.isPro { manage } else if pro.access == .checking {
                AnalysisNotice(kind: .loading("Checking your subscription…"))
            } else { offer }
            footer
        }
        .task { await pro.loadProducts() }
        .task { await pro.refresh() }
        .manageSubscriptionsSheet(isPresented: $managing)
        .onChange(of: managing) { showing in if !showing { Task { await pro.refresh() } } }
        .alert("Progressa Pro", isPresented: Binding(get: { pro.notice != nil }, set: { if !$0 { pro.notice = nil } })) {
            Button("OK") { pro.notice = nil }
        } message: { Text(pro.notice ?? "") }
    }

    private var features: some View {
        PGCard {
            ForEach(ProFeature.allCases) { feature in
                HStack(alignment: .top, spacing: PGSpacing.md) {
                    Image(systemName: feature.systemImage).font(.system(size: 16, weight: .semibold)).foregroundStyle(accent.text)
                        .frame(width: 24, height: 22).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feature.title).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                        Text(feature.text).font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Without Pro

    @ViewBuilder private var offer: some View {
        if pro.isUsedByOtherAccount {
            PGBanner(title: "Used by another account", message: SubscriptionModel.otherAccount, systemImage: "person.2")
        } else {
            if !pro.isConfirmed {
                PGCard {
                    Text("We could not check whether you already have Pro. Try again before you subscribe.").font(PGFont.body()).foregroundStyle(PGColor.ink)
                    Button("Try again") { Task { await pro.refresh() } }.buttonStyle(.pgSecondary)
                }
            }
            if case let .failed(text) = pro.productState {
                AnalysisNotice(kind: .failed(text) { Task { await pro.loadProducts() } })
            } else if let product {
                PGCard {
                    ForEach(pro.products) { item in
                        PGChoiceRow(title: item.period.title, subtitle: subtitle(item), isSelected: item == product) { chosen = item.period }
                    }
                }
                Button { Task { await pro.purchase(product) } } label: {
                    if pro.isBusy { ProgressView() } else { Text("Subscribe for \(product.priceText)") }
                }
                .buttonStyle(.pgPrimary).disabled(pro.isBusy || pro.isWaitingForApproval)
                Text("\(product.priceText), charged to your Apple account. The subscription renews every \(product.period.unit) for the same price until you cancel, at least 24 hours before the end of the \(product.period.unit). You can cancel at any time in your Apple account settings.")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            } else {
                AnalysisNotice(kind: .loading("Loading prices…"))
            }
        }
    }

    private func subtitle(_ product: ProProduct) -> String {
        guard product.period == .yearly, let saving = ProProduct.yearlySaving(pro.products) else { return product.priceText }
        return "\(product.priceText) · \(saving)% less than monthly"
    }

    // MARK: With Pro

    @ViewBuilder private var manage: some View {
        if pro.canManage {
            Button("Manage subscription") { managing = true }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            if !pro.isPro {
                Button("Restore purchases") { Task { await pro.restore() } }.frame(minHeight: PGMetrics.minTouchTarget).disabled(pro.isBusy)
            }
            HStack(spacing: PGSpacing.xl) {
                Link("Terms of Service", destination: ProgressaLegal.terms).frame(minHeight: PGMetrics.minTouchTarget)
                Link("Privacy Policy", destination: ProgressaLegal.privacy).frame(minHeight: PGMetrics.minTouchTarget)
            }
        }
        .font(PGFont.captionBold()).foregroundStyle(accent.text)
        .frame(maxWidth: .infinity)
    }
}

/// How the subscription stands, in one line.
enum ProStatus {
    @MainActor static func text(_ pro: SubscriptionModel) -> String {
        switch pro.access {
        case .checking: "Checking your subscription…"
        case .free: pro.isWaitingForApproval ? "Waiting for approval" : "Full history, Progress Index and more"
        case .pro: text(pro.subscription)
        }
    }

    static func text(_ subscription: ProgressaSubscription?, now: Date = .now) -> String {
        // Bought on this phone, and the server has not confirmed it yet.
        guard let subscription, subscription.isPro else { return "Active" }
        guard let end = subscription.currentPeriodEnd else { return "Active" }
        let day = end.formatted(date: .long, time: .omitted)
        guard subscription.isFromApple else {
            // Given for good is stored as a date far away.
            return end.timeIntervalSince(now) > 5 * 365 * 86_400 ? "Added to your account" : "Added to your account until \(day)"
        }
        let plan = subscription.billingPeriod == "yearly" ? "Yearly" : subscription.billingPeriod == "monthly" ? "Monthly" : "Active"
        switch subscription.willRenew {
        case true?: return "\(plan), renews on \(day)"
        case false?: return "\(plan), ends on \(day)"
        case nil: return "\(plan), paid until \(day)"
        }
    }
}

/// Progressa Pro under Me.
struct ProSection: View {
    @EnvironmentObject private var pro: SubscriptionModel
    @State private var managing = false

    var body: some View {
        Section {
            NavigationLink { ProView() } label: {
                PGNavRow(title: "Progressa Pro", subtitle: ProStatus.text(pro), systemImage: "star")
            }
            if pro.canManage {
                Button { managing = true } label: {
                    PGNavRow(title: "Manage subscription", subtitle: "Change or cancel in the App Store", systemImage: "creditcard")
                }
                .manageSubscriptionsSheet(isPresented: $managing)
                .onChange(of: managing) { showing in if !showing { Task { await pro.refresh() } } }
            }
        } header: { Text("Subscription").pgHeader() }
        .pgRow()
    }
}

// MARK: Plateaus

struct PlateauCard: View {
    @EnvironmentObject private var model: ProgressaModel
    let workouts: [AnalysisWorkout]
    var now = Date.now

    var body: some View {
        let plateaus = StrengthPlateauMath.plateaus(workouts, now: now)
        PGCard {
            Text("Plateaus").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            Text(plateaus.isEmpty
                 ? "No stalled exercises. An exercise shows up here when 4 or more workouts in 6 weeks did not beat your best of the 12 weeks before."
                 : "You still train these, but your estimated 1RM has not gone up for 6 weeks or longer.")
                .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            ForEach(plateaus) { plateau in
                HStack(spacing: PGSpacing.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plateau.name).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                        Text("Best \(weight(plateau.bestE1rm)) on \(plateau.bestDate.formatted(.dateTime.day().month(.abbreviated))), last 6 weeks \(weight(plateau.recentE1rm))")
                            .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    }
                    Spacer(minLength: 0)
                    Text("\(plateau.weeksSinceBest(now: now)) weeks").font(PGFont.captionBold()).foregroundStyle(PGColor.warning)
                }
                .frame(minHeight: PGMetrics.minTouchTarget)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func weight(_ kg: Double) -> String {
        "\(model.workoutWeightForDisplay(kg).formatted(.number.precision(.fractionLength(0...1)))) \(model.workoutWeightUnit)"
    }
}
