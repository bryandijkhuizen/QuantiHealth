import SwiftUI

/// Health > Today (docs/design/screens/HealthToday.dc.html). Native large-title nav bar
/// instead of the mockup's custom in-content header, same chrome choice as RDWorkoutLogScreen.
/// All values come from AppModel's existing scoring engine and HealthSummary — nothing here
/// is new data, this only replaces the old TodayView's presentation.
struct RDHealthTodayScreen: View {
    @EnvironmentObject private var model: AppModel
    @Binding var mode: RDMode
    @State private var todayMindfulMinutes: Double?

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                HStack {
                    Spacer()
                    ShareLink(item: shareText) { Image(systemName: "square.and.arrow.up").foregroundStyle(RDColor.primary) }
                }
                .padding(.top, RDSpacing.xs)
                if let resume = ActiveWorkoutSession.persistedSummary() {
                    resumeWorkoutCard(resume)
                }
                bodyBatteryCard
                mindCard
                RDCard {
                    // RDStatGrid takes a fixed [RDStatTile] array, so it can't host a
                    // NavigationLink in just one cell; the grid is inlined here (same
                    // 2-column/RDSpacing.lg layout) so the HRV tile alone can link to Heart.
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RDSpacing.lg), count: 2), alignment: .leading, spacing: RDSpacing.lg) {
                        RDStatTile(value: hasEnoughRecoveryData ? "\(model.recovery.score)" : "No data", label: "Recovery", valueSuffix: hasEnoughRecoveryData ? "%" : nil)
                        RDStatTile(value: model.dailyScores.strain.score.formatted(.number.precision(.fractionLength(1))), label: "Strain", valueSuffix: "/ 21")
                        RDStatTile(value: model.summary.hasSleepData ? "\(model.dailyScores.sleep.score)" : "No data", label: "Sleep", valueSuffix: model.summary.hasSleepData ? "%" : nil)
                        NavigationLink(value: RDHealthRoute.heart(.trend(metric: .hrv, period: .week, selected: nil))) {
                            RDStatTile(value: model.summary.hrvMs > 0 ? "\(Int(model.summary.hrvMs))" : "No data", label: "HRV", valueSuffix: model.summary.hrvMs > 0 ? "ms" : nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
                activityCard
                nutritionCard
                if let latest = model.displayWorkouts.first { latestWorkoutCard(latest) }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 110)
            .rdReportScrollOffset()
        }
        .coordinateSpace(name: "rdScroll")
        .background(RDColor.background)
    }

    private var shareText: String {
        "Body Battery \(model.dailyScores.bodyBattery.score)% · Recovery \(model.recovery.score)% · Strain \(model.dailyScores.strain.score.formatted(.number.precision(.fractionLength(1))))/21"
    }

    /// Recovery (and Body Battery, which is derived from it + sleep) must read as
    /// "Not enough data yet" rather than a literal 0%/low number when almost nothing was
    /// actually measured — dec11 handoff problem 4. `confidence` is 0 only when the day has
    /// no HRV, resting heart rate, sleep, respiratory or temperature signal at all; a low but
    /// nonzero confidence still means at least one real signal fed the score, so it's shown.
    private var hasEnoughRecoveryData: Bool { model.recovery.confidence > 0.1 }

    private var bodyBatteryCard: some View {
        RDCard {
            HStack(spacing: RDSpacing.xl) {
                ZStack {
                    Circle().stroke(RDColor.separator, lineWidth: 12)
                    Circle()
                        .trim(from: 0, to: hasEnoughRecoveryData ? Double(model.dailyScores.bodyBattery.score) / 100 : 0)
                        .stroke(RDColor.success, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        if hasEnoughRecoveryData {
                            Text("\(model.dailyScores.bodyBattery.score)").font(.system(size: 26, weight: .heavy)).foregroundStyle(RDColor.ink)
                            Text("%").font(RDFont.bodyBold()).foregroundStyle(RDColor.muted)
                        } else {
                            Text("–").font(.system(size: 26, weight: .heavy)).foregroundStyle(RDColor.ink)
                        }
                    }
                }
                .frame(width: 100, height: 100)
                VStack(alignment: .leading, spacing: 6) {
                    Text("BODY BATTERY").font(RDFont.captionBold()).tracking(0.5).foregroundStyle(RDColor.success)
                    Text(hasEnoughRecoveryData ? model.dailyScores.bodyBattery.title : "Not enough data yet").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(hasEnoughRecoveryData ? model.dailyScores.bodyBattery.summary : "No sleep or heart-rate data from last night.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
        }
    }

    private var activityCard: some View {
        RDCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Steps").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Text(model.summary.steps.formatted(.number.precision(.fractionLength(0)))).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Active energy").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Text("\(Int(model.summary.activeEnergyKcal)) kcal").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var hasNutritionData: Bool {
        model.summary.dietaryEnergyKcal > 0 || model.summary.dietaryWaterMl > 0
    }

    private var nutritionCard: some View {
        RDCard {
            HStack(spacing: RDSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RDColor.warningTint)
                    Image(systemName: "drop.fill").foregroundStyle(RDColor.warningText)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nutrition & hydration").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    if hasNutritionData {
                        Text("\(Int(model.summary.dietaryEnergyKcal)) kcal · \(Int(model.summary.dietaryWaterMl)) ml").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    } else {
                        Text("Nothing logged today").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
                Spacer()
            }
        }
    }

    /// Training mode's workout screens are the only place this shows live (see
    /// RDTrainingTabs.onAppear in RDAppShell), so switching away to Health mode mid-workout
    /// otherwise left no sign of it anywhere until you thought to switch back. Reading the
    /// persisted snapshot directly (rather than needing a live ActiveWorkoutSession, which
    /// Health mode has no reason to own) keeps this cheap to show here too.
    private func resumeWorkoutCard(_ resume: (title: String, startedAt: Date)) -> some View {
        // Goes through the same handoff flag RDTrainingTabs.onAppear checks, rather than
        // just flipping `mode`, so this actually jumps straight into the active workout
        // (not just onto Training Today's own card) — a plain `mode = .training` here would
        // otherwise land one screen short of what tapping "Resume" implies.
        Button { model.handoffToActiveWorkoutRequested = true } label: {
            RDCard {
                HStack(spacing: RDSpacing.md) {
                    Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(RDColor.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Workout in progress").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                        Text("\(resume.title) · started \(resume.startedAt.formatted(date: .omitted, time: .shortened))")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(RDColor.muted)
                }
            }
        }
        .buttonStyle(.plain)
    }

    /// "Op Health › Today een kleine Mind-kaart: mindful minuten vandaag + 'Start'"
    /// (docs/design/mind/PROMPT.md §1) — loaded independently of AppModel's own summary,
    /// since mindful minutes come from a dedicated HealthKit query (MindKitService), not
    /// anything AppModel already fetches.
    private var mindCard: some View {
        RDCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mindful minutes today").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    if let todayMindfulMinutes {
                        Text("\(Int(todayMindfulMinutes)) min").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                    } else {
                        Text("—").font(RDFont.cardTitle()).foregroundStyle(RDColor.muted)
                    }
                }
                Spacer()
                NavigationLink(value: RDMindRoute.setup(.calmDown)) {
                    Text("Start")
                        .font(RDFont.bodyBold()).foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(RDColor.mind, in: Capsule())
                }
            }
        }
        .task {
            todayMindfulMinutes = try? await MindKitService.shared.todayMindfulMinutes()
        }
    }

    private func latestWorkoutCard(_ workout: Workout) -> some View {
        NavigationLink(value: RDHealthRoute.workoutDetail(workout)) {
            RDCard {
                Text("Latest workout · \(workout.startTime.formatted(date: .omitted, time: .shortened))").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                HStack(alignment: .firstTextBaseline) {
                    Text(workout.title).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                    Spacer()
                    Text("\(Int(workout.effectiveDurationMinutes)) min" + (workout.energyAvailable == false ? "" : " · \(Int(workout.effectiveEnergyKcal)) kcal"))
                        .font(RDFont.bodyBold())
                        .foregroundStyle(RDColor.ink)
                }
                RDRowDivider()
                statusFooter(workout)
            }
        }
        .buttonStyle(.plain)
    }

    private func statusFooter(_ workout: Workout) -> some View {
        Text("Saved to Apple Health").font(RDFont.captionBold()).foregroundStyle(RDColor.success)
    }
}
