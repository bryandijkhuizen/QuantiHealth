import SwiftUI

/// Welcome: shown the first time. Connect Apple Health, then set up a plan or start logging without one.
struct WelcomeScreen: View {
    let onPlan: () -> Void
    let onLog: () -> Void

    @Environment(VitaplateHealthKitService.self) private var health: VitaplateHealthKitService?
    @State private var isConnecting = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: VPSpacing.xxl) {
                    HStack(spacing: VPSpacing.m) {
                        Image("Logomark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 64, height: 64)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: "vitaplate").vpText(.metricMedium).accessibilityAddTraits(.isHeader)
                            Text(String(localized: "a product by Quantivita")).vpText(.small, color: VPColor.inkMuted)
                        }
                    }
                    .padding(.top, VPSpacing.xxl)
                    VStack(alignment: .leading, spacing: VPSpacing.m) {
                        Text(String(localized: "Log what you eat.\nKnow what is left."))
                            .vpText(.screenTitle)
                            .minimumScaleFactor(0.7)
                        Text(String(localized: "One daily maximum, three macros, nothing else to keep track of."))
                            .vpText(.cardTitle, color: VPColor.inkMuted)
                    }
                    if let health, health.state != .unavailable {
                        VStack(spacing: 0) {
                            VPLine()
                            healthRow(health)
                            VPLine()
                        }
                    }
                }
                .padding(.horizontal, VPSpacing.xl)
                .padding(.bottom, VPSpacing.xl)
            }
            VPLine()
            VStack(spacing: VPSpacing.xs) {
                Button(String(localized: "Set up my plan"), action: onPlan).buttonStyle(.vpPrimary)
                Button(String(localized: "Log without a plan"), action: onLog).buttonStyle(.vpQuiet)
            }
            .padding(.horizontal, VPSize.screenMargin)
            .padding(.top, VPSpacing.s)
            .padding(.bottom, VPSpacing.xs)
        }
        .background(VPColor.ground.ignoresSafeArea())
    }

    private func healthRow(_ health: VitaplateHealthKitService) -> some View {
        HStack(spacing: VPSpacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Apple Health").vpText(.bodyStrong)
                Text(String(localized: "Reads your weight and energy, saves what you log"))
                    .vpText(.small, color: VPColor.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if health.state == .connected {
                Label(String(localized: "Connected"), systemImage: "checkmark")
                    .font(VPTextStyle.bodyStrong.font)
                    .foregroundStyle(VPColor.honeyText)
            } else {
                Button(String(localized: "Connect")) {
                    isConnecting = true
                    Task {
                        await health.connect()
                        isConnecting = false
                    }
                }
                .buttonStyle(.vpSecondaryCompact)
                .disabled(isConnecting)
                .accessibilityLabel(String(localized: "Connect Apple Health"))
            }
        }
        .padding(.vertical, VPSpacing.s)
    }
}
