import SwiftUI

/// Fase 1 deliverable: every redesign base component in one screen, with mock data only —
/// no AppModel dependency. Reached from Settings > Developer while the redesign is behind
/// its feature flag (see Fase 2 for the flag itself).
struct RDComponentPreviewView: View {
    @State private var side = "Both"
    @State private var filter = "All"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.xl) {
                group("Buttons") {
                    VStack(spacing: RDSpacing.sm) {
                        RDButton(title: "Merge activities", style: .primary, size: .large) {}
                        RDButton(title: "Merge with previous or next", systemImage: "arrow.triangle.merge", style: .tint, size: .medium) {}
                        HStack(spacing: RDSpacing.sm) {
                            RDButton(title: "Merge", style: .primary, size: .small, fillWidth: false) {}
                        }
                    }
                }

                group("Card + stat tiles") {
                    RDCard {
                        Text("Strength training").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                        RDStatRow(tiles: [
                            RDStatTile(value: "39", label: "Time", valueSuffix: "min"),
                            RDStatTile(value: "7 · 18", label: "Exercises · sets"),
                            RDStatTile(value: "205", label: "kcal"),
                        ])
                        RDRowDivider()
                        RDWorkoutStatusFooter(
                            chips: [RDInlineStatusChip(text: "Saved to Apple Health", tone: .success)]
                        )
                    }
                }

                group("Stat grid") {
                    RDCard {
                        RDStatGrid(tiles: [
                            RDStatTile(value: "39 min", label: "Duration", valueSize: 24),
                            RDStatTile(value: "206 kcal", label: "Energy", valueSize: 24),
                            RDStatTile(value: "110 bpm", label: "Avg heart rate", valueSize: 24),
                            RDStatTile(value: "141 bpm", label: "Max heart rate", valueSize: 24),
                        ])
                    }
                }

                group("Status rows") {
                    RDCard {
                        RDLinkStatusRow(kind: .health, title: "Apple Health", status: "Source", statusColor: RDColor.success)
                        RDLinkStatusRow(kind: .progressa, title: "Progressa", status: "Linked · 7 exercises", statusColor: RDColor.success)
                    }
                }

                group("Segmented control") {
                    RDCard {
                        RDSegmentedControl(
                            options: [("Both", "Both"), ("Left", "Left"), ("Right", "Right")],
                            selection: $side
                        )
                    }
                }

                group("Filter chips") {
                    HStack(spacing: 6) {
                        ForEach(["All", "Chest", "Back", "Shoulders", "Legs"], id: \.self) { option in
                            RDFilterChip(title: option, selected: filter == option) { filter = option }
                        }
                    }
                }

                group("Tab bar") {
                    ZStack { RDTabBarPreview() }.frame(height: 90)
                }
            }
            .padding(RDSpacing.lg)
        }
        .background(RDColor.background)
        .navigationTitle("Redesign components")
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: RDSpacing.sm) {
            RDSectionHeader(title: title)
            content()
        }
    }
}

private struct RDTabBarPreview: View {
    @State private var selection = 0
    var body: some View {
        RDTabBar(
            items: [
                RDTabItem(title: "Today", systemImage: "sun.max.fill"),
                RDTabItem(title: "Trends", systemImage: "chart.xyaxis.line"),
                RDTabItem(title: "Mind", systemImage: "figure.mind.and.body"),
                RDTabItem(title: "Log", systemImage: "list.bullet"),
                RDTabItem(title: "You", systemImage: "person.crop.circle"),
            ],
            selection: $selection
        )
        .padding(.horizontal, RDSpacing.lg)
    }
}

#Preview {
    NavigationStack { RDComponentPreviewView() }
}
