import SwiftData
import SwiftUI

/// Meals in your day: which of the seven moments show on Today.
struct MealsScreen: View {
    let day: Date
    @Query private var slots: [MealSlot]
    @Query private var entries: [LogEntry]
    @Environment(\.dismiss) private var dismiss

    init(day: Date) {
        self.day = day
        _entries = Query(filter: LogEntry.on(day))
    }

    private var ordered: [MealSlot] { slots.sorted { $0.kind.position < $1.kind.position } }
    private var enabledCount: Int { slots.filter(\.isEnabled).count }

    var body: some View {
        VPDetailScreen(title: String(localized: "Meals in your day")) {
            Text(String(localized: "Choose which moments you see on Today. They stay in the order of your day."))
                .vpText(.small, color: VPColor.inkMuted)
                .padding(.horizontal, VPSpacing.xxs)
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(ordered) { slot in
                        if slot.kind != ordered.first?.kind { VPLine().padding(.horizontal, VPSpacing.m) }
                        Toggle(isOn: Binding(get: { slot.isEnabled }, set: { slot.isEnabled = $0 })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(slot.kind.title).vpText(.bodyStrong)
                                Text(subtitle(slot.kind)).vpText(.small, color: VPColor.inkMuted)
                            }
                        }
                        .toggleStyle(VPToggleStyle())
                        // At least one meal stays on, or there would be nowhere to log.
                        .disabled(slot.isEnabled && enabledCount <= 1)
                        .padding(.horizontal, VPSpacing.m)
                        .padding(.vertical, VPSpacing.s)
                    }
                }
            }
            Text(String(localized: "Turn one off while it has food today? It stays visible until tomorrow."))
                .vpText(.small, color: VPColor.inkMuted)
                .padding(.horizontal, VPSpacing.xxs)
        } bar: {
            Button(String(localized: "Done")) { dismiss() }.buttonStyle(.vpPrimary)
        }
    }

    private func subtitle(_ meal: MealKind) -> String {
        let kcal = entries.filter { $0.meal == meal }.map(\.nutrients).total().kcal
        if entries.contains(where: { $0.meal == meal }) {
            return String(localized: "\(DisplayFormat.whole(kcal)) kcal today")
        }
        switch meal {
        case .breakfast, .lunch, .dinner: return String(localized: "Nothing logged yet")
        case .afterBreakfast: return String(localized: "Morning snack")
        case .afterLunch: return String(localized: "Afternoon snack")
        case .afterDinner: return String(localized: "Evening snack")
        case .snacks: return String(localized: "One place for everything in between")
        }
    }
}
