import SwiftData
import SwiftUI

extension HealthEntry {
    init(_ entry: LogEntry) {
        self.init(id: entry.id, day: entry.day, loggedAt: entry.createdAt, name: entry.name, nutrients: entry.nutrients)
    }
}

extension Expenditure {
    /// Where the number comes from, to finish a sentence: "…, the average of 21 days in Apple Health."
    var sourceText: String {
        switch self {
        case let .measured(_, days): String(localized: "the average of \(days) days in Apple Health")
        case .estimated: String(localized: "an estimate from your details")
        }
    }
}

extension Optional where Wrapped == VitaplateHealthKitService {
    /// What this person burns a day: measured by Apple Health when it has enough days, otherwise estimated.
    @MainActor
    func expenditure(for facts: PersonFacts, today: Date = .now) -> Expenditure {
        let year = Calendar.current.component(.year, from: today)
        return ExpenditureRule.best(days: self?.snapshot.energyDays ?? [], today: today, fallback: facts.expenditure(in: year))
    }
}

/// Keeps Apple Health and the app in step while Health is connected. Shows nothing.
struct HealthSyncView: View {
    let health: VitaplateHealthKitService
    @Query private var entries: [LogEntry]
    @Query private var profiles: [Profile]
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let stamps = entries.map(HealthEntry.init)
        Color.clear
            .task { await health.refresh() }
            .onChange(of: phase) {
                if phase == .active { Task { await health.refresh() } }
            }
            .task(id: stamps) { health.sync(stamps) }
            .onChange(of: health.snapshot, initial: true) { profiles.first?.take(health.snapshot) }
            .accessibilityHidden(true)
    }
}

/// Apple Health on the Plan screen: connect it, or see what it gives.
struct HealthCard: View {
    @Environment(VitaplateHealthKitService.self) private var health: VitaplateHealthKitService?
    @State private var isConnecting = false

    var body: some View {
        if let health, health.state != .unavailable {
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.s) {
                    HStack(spacing: VPSpacing.s) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Apple Health").vpText(.bodyStrong)
                            Text(health.state == .connected
                                ? String(localized: "Connected")
                                : String(localized: "Reads your weight and energy, saves what you log"))
                                .vpText(.small, color: VPColor.inkMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        if health.state == .notConnected {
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
                    if health.state == .connected {
                        if ExpenditureRule.measuredAverage(health.snapshot.energyDays, today: .now) == nil {
                            Text(String(localized: "No energy found for 7 full days, so what you burn is an estimate. If you did not allow reading, turn it on in Settings, under Health, Data Access & Devices."))
                                .vpText(.small, color: VPColor.inkMuted)
                        }
                        if !health.savesFood {
                            Text(String(localized: "Vitaplate may not save food to Apple Health. You can allow it in the same place."))
                                .vpText(.small, color: VPColor.inkMuted)
                        }
                    }
                }
            }
        }
    }
}
