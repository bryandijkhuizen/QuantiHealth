import SwiftUI

/// Fase 1 deliverable: every redesign base component in one screen, with mock data only —
/// no AppModel dependency. Reached from Settings > Developer while the redesign is behind
/// its feature flag (see Fase 2 for the flag itself).
struct RDComponentPreviewView: View {
    @State private var mode: RDMode = .health
    @State private var side = "Both"
    @State private var rir = 1
    @State private var filter = "All"
    @State private var kg = 7
    @State private var reps = 9
    @State private var stravaSelection: String? = "INCLINE_BARBELL_BENCH_PRESS"

    private let sampleStravaExercises = [
        "INCLINE_BARBELL_BENCH_PRESS", "FLAT_DUMBBELL_BENCH_PRESS", "CABLE_CHEST_FLY",
        "WIDE_PULL_UP", "SEATED_CABLE_ROW", "CONVENTIONAL_DEADLIFT", "LAT_PULLDOWN",
        "ARNOLD_PRESS", "LATERAL_RAISE", "OVERHEAD_SHOULDER_PRESS",
        "ALTERNATING_ROTATIONAL_DUMBBELL_CURL", "CABLE_BICEPS_CURL",
        "TRICEPS_ROPE_PUSHDOWN", "WEIGHTED_CHEST_DIP",
        "BACK_SQUAT", "ROMANIAN_DEADLIFT", "WALKING_LUNGE", "SEATED_CALF_RAISE",
        "HIP_THRUST", "CABLE_GLUTE_KICKBACK",
        "AB_WHEEL_ROLLOUT", "HANGING_LEG_RAISE", "PLANK",
        "ASSAULT_BIKE", "KETTLEBELL_SWING",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.xl) {
                group("Mode toggle") { RDModeToggle(mode: $mode) }

                group("Buttons") {
                    VStack(spacing: RDSpacing.sm) {
                        RDButton(title: "Upload to Strava", systemImage: "arrow.up", style: .strava, size: .large) {}
                        RDButton(title: "Merge activities", style: .primary, size: .large) {}
                        RDButton(title: "Merge with previous or next", systemImage: "arrow.triangle.merge", style: .tint, size: .medium) {}
                        RDButton(title: "Sync center", style: .outline, size: .compact) {}
                        HStack(spacing: RDSpacing.sm) {
                            RDButton(title: "Upload", style: .strava, size: .small, fillWidth: false) {}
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
                            chips: [RDInlineStatusChip(text: "Not on Strava", tone: .strava)],
                            actionTitle: "Upload", action: {}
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
                        RDLinkStatusRow(kind: .strava, title: "Strava", status: "Not uploaded", statusColor: RDColor.stravaTintText)
                    }
                }

                group("Segmented control + stepper + RIR chips") {
                    RDCard {
                        RDSegmentedControl(
                            options: [("Both", "Both"), ("Left", "Left"), ("Right", "Right")],
                            selection: $side
                        )
                        HStack(spacing: RDSpacing.sm) {
                            RDStepper(value: "\(kg)", label: "kg", onDecrement: { kg -= 1 }, onIncrement: { kg += 1 })
                            RDStepper(value: "\(reps)", label: "reps", onDecrement: { reps -= 1 }, onIncrement: { reps += 1 })
                        }
                        HStack(spacing: 6) {
                            ForEach(["0", "1", "2", "3", "4+"], id: \.self) { option in
                                RDChoiceChip(title: option, selected: rir == Int(option) ?? 4) { rir = Int(option) ?? 4 }
                            }
                        }
                    }
                }

                group("Filter chips") {
                    HStack(spacing: 6) {
                        ForEach(["All", "Chest", "Back", "Shoulders", "Legs"], id: \.self) { option in
                            RDFilterChip(title: option, selected: filter == option) { filter = option }
                        }
                    }
                }

                group("Set table") {
                    RDCard {
                        RDSetTableHeader()
                        RDSetRow(index: 1, previous: "20 × 10", kg: "20", reps: "10", rir: "–")
                        RDSetRow(index: 2, previous: "30 × 6", kg: "30", reps: "6", rir: "0")
                    }
                }

                group("Strava exercise picker") {
                    RDCard {
                        RDStravaExercisePickerField(
                            exerciseName: "Incline Smith Machine Chest Press",
                            muscleGroup: .chest,
                            options: sampleStravaExercises,
                            selection: $stravaSelection
                        )
                        Text("Sample list of \(sampleStravaExercises.count) exercises — the real list has 655, served live via AppModel.stravaExerciseTypes.")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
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
                RDTabItem(title: "Log", systemImage: "list.bullet"),
                RDTabItem(title: "Index", systemImage: "chart.line.uptrend.xyaxis"),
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
