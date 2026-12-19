import SwiftUI

/// Health > Today (docs/design/screens/HealthToday.dc.html). Native large-title nav bar
/// instead of the mockup's custom in-content header, same chrome choice as RDWorkoutLogScreen.
/// All values come from AppModel's existing scoring engine and HealthSummary — nothing here
/// is new data, this only replaces the old TodayView's presentation.
struct RDHealthTodayScreen: View {
    @EnvironmentObject private var model: AppModel
    @Binding var mode: RDMode
    @State private var todayMindfulMinutes: Double?
    @State private var todayActivity = TodayActivity()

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
                stressCard
                baselineCalibrationCard
                mindCard
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RDSpacing.md), count: 2), spacing: RDSpacing.md) {
                    insightTile(title: "Recovery", value: hasEnoughRecoveryData ? "\(model.recovery.score)" : "No data", unit: hasEnoughRecoveryData ? "%" : nil, status: recoveryStatusText, chart: recoveryInsight, color: RDColor.mind, route: .recovery)
                    insightTile(title: "Strain", value: model.dailyScores.strain.score.formatted(.number.precision(.fractionLength(1))), unit: "/ 21", status: model.dailyScores.strain.label, chart: strainInsight, color: RDColor.primary, route: .trainingLoad)
                    insightTile(title: "HRV", value: hrvInsight.latest.map { "\(Int($0.rounded()))" } ?? "No data", unit: hrvInsight.latest == nil ? nil : "ms", status: Self.statusText(hrvInsight, unit: "ms", goodDirection: .higherIsBetter), chart: hrvInsight, color: RDColor.health, route: .heart(.trend(metric: .hrv, period: .month, selected: nil)))
                    insightTile(title: "Resting HR", value: rhrInsight.latest.map { "\(Int($0.rounded()))" } ?? "No data", unit: rhrInsight.latest == nil ? nil : "bpm", status: Self.statusText(rhrInsight, unit: "bpm", goodDirection: .lowerIsBetter), chart: rhrInsight, color: RDColor.health, route: .heart(.trend(metric: .restingHeartRate, period: .month, selected: nil)))
                }
                lastNightCard
                activityCard
                nutritionCard
                if let latest = model.displayWorkouts.first { latestWorkoutCard(latest) }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 130)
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
        NavigationLink(value: RDHealthRoute.bodyBattery) {
            RDCard {
                HStack(spacing: RDSpacing.lg) {
                    RDBatteryRing(score: hasEnoughRecoveryData ? model.dailyScores.bodyBattery.score : nil, size: 96, lineWidth: 12)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("BODY BATTERY").font(RDFont.captionBold()).tracking(0.5).foregroundStyle(RDColor.success)
                        Text(hasEnoughRecoveryData ? model.dailyScores.bodyBattery.title : "Not enough data yet")
                            .font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(hasEnoughRecoveryData ? model.dailyScores.bodyBattery.summary : "No sleep or heart-rate data from last night.")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if hasEnoughRecoveryData {
                    RDRowDivider()
                    RDDetailHint(text: "Why \(model.dailyScores.bodyBattery.score)? See what charged and drained it")
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var stressCard: some View {
        NavigationLink(value: RDHealthRoute.stress) {
            RDCard {
                HStack(spacing: RDSpacing.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("STRESS").font(RDFont.captionBold()).tracking(0.5).foregroundStyle(RDColor.mind)
                        if let stress = model.stress {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(stress.score)").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                                Text(stress.level.label).font(RDFont.bodyBold()).foregroundStyle(stress.level.color)
                            }
                            Text("Average today from heart rate and HRV at rest")
                                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        } else {
                            Text("Not measured yet").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                            Text("Needs an hour of still, awake time with your watch on")
                                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Insights (docs/design/insights/screens/HealthTodayV2.dc.html)

    private var hrvInsight: MetricInsight { MetricInsight.make(model.baselineHistory.hrv, days: 14, latest: model.summary.hrvMs, logScale: true) }
    private var rhrInsight: MetricInsight { MetricInsight.make(model.baselineHistory.restingHeartRate, days: 14, latest: model.summary.restingHeartBpm) }
    private var scorePoints: [DailyScorePoint] { model.scoreHistory(days: 14) }
    private var recoveryInsight: MetricInsight {
        let series = scorePoints.compactMap { point in point.recovery.map { BiomarkerSample(date: point.date, value: Double($0)) } }
        return MetricInsight.make(series, days: 14)
    }
    private var strainInsight: MetricInsight {
        MetricInsight.make(scorePoints.map { BiomarkerSample(date: $0.date, value: $0.strain) }, days: 14)
    }
    private var recoveryStatusText: String {
        switch model.recovery.calibrationStatus {
        case .ready: return model.recovery.label
        default: return "Still learning your baseline"
        }
    }

    static func statusText(_ insight: MetricInsight, unit: String, goodDirection: BiomarkerGoodDirection) -> String {
        switch insight.status {
        case .noData: return "No reading yet"
        case .calibrating(let collected, let needed): return "Baseline \(collected)/\(needed) days"
        case .withinNormal:
            guard let range = insight.range else { return "Within your normal" }
            return "Normal \(Int(range.lower.rounded()))–\(Int(range.upper.rounded())) \(unit)"
        case .above, .below:
            guard let range = insight.range, let latest = insight.latest else { return "Outside your normal" }
            let edge = insight.status == .above ? range.upper : range.lower
            let delta = latest - edge
            let good = goodDirection.isImprovement(change: delta)
            return "\(delta > 0 ? "↑" : "↓") \(Int(abs(delta).rounded())) \(insight.status == .above ? "above" : "below") normal\(good ? " · good" : "")"
        }
    }

    private func insightTile(title: String, value: String, unit: String?, status: String, chart: MetricInsight, color: Color, route: RDHealthRoute) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(RDFont.captionBold()).foregroundStyle(RDColor.muted).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(RDColor.inactiveBorder)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value).font(.system(size: 26, weight: .heavy)).foregroundStyle(RDColor.ink)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if let unit { Text(unit).font(RDFont.captionBold()).foregroundStyle(RDColor.muted).lineLimit(1) }
                }
                if chart.daily.count > 1 {
                    RDBaselineBandChart(title: title, unit: unit ?? "", daily: chart.daily, range: chart.range, color: color, compact: true)
                } else {
                    Spacer(minLength: 44)
                }
                Text(status).font(.system(size: 12, weight: .semibold)).foregroundStyle(RDColor.muted).lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, RDSpacing.lg).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// Shown while HRV or resting heart rate is still short of a ready baseline.
    @ViewBuilder private var baselineCalibrationCard: some View {
        let collected = min(hrvInsight.daysCollected, rhrInsight.daysCollected)
        if collected < BaselineEngine.readyDays {
            VStack(alignment: .leading, spacing: RDSpacing.sm) {
                HStack {
                    Text("Building your personal baseline").font(RDFont.captionBold())
                    Spacer()
                    Text("\(collected) / \(BaselineEngine.readyDays) days").font(RDFont.captionBold())
                }
                ProgressView(value: Double(collected), total: Double(BaselineEngine.readyDays)).tint(RDColor.primary)
                Text(collected < BaselineEngine.minimumDays
                     ? "Scores are rough until \(BaselineEngine.minimumDays) nights of HRV and resting heart rate are in."
                     : "Scores already use your own HRV and resting heart rate. They get steadier as more nights come in.")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(RDColor.primaryTintText)
            .padding(RDSpacing.md)
            .background(RDColor.primaryTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private struct VitalRow: Identifiable {
        let name: String
        let insight: MetricInsight
        let valueText: String
        var id: String { name }
    }

    private var vitalRows: [VitalRow] {
        let history = model.baselineHistory
        let respiratory = MetricInsight.make(history.respiratoryRate, days: 1, latest: model.summary.respiratoryRate)
        let wrist = MetricInsight.make(history.wristTemperature, days: 1, latest: model.summary.wristTemperatureC)
        let oxygen = MetricInsight.make(history.oxygenSaturation, days: 1, latest: model.summary.oxygenSaturation)
        let sleep = MetricInsight.make(history.sleepMinutes, days: 1, latest: model.summary.sleepMinutes)
        var wristText = ""
        if let value = wrist.latest {
            if let center = wrist.range?.center {
                let delta = value - center
                wristText = (delta >= 0 ? "+" : "−") + abs(delta).formatted(.number.precision(.fractionLength(1))) + " °C"
            } else {
                wristText = value.formatted(.number.precision(.fractionLength(1))) + " °C"
            }
        }
        let sleepMinutes = Int(sleep.latest ?? 0)
        return [
            VitalRow(name: "HRV", insight: hrvInsight, valueText: "\(Int((hrvInsight.latest ?? 0).rounded())) ms"),
            VitalRow(name: "Resting HR", insight: rhrInsight, valueText: "\(Int((rhrInsight.latest ?? 0).rounded())) bpm"),
            VitalRow(name: "Respiratory", insight: respiratory, valueText: (respiratory.latest ?? 0).formatted(.number.precision(.fractionLength(1))) + " /min"),
            VitalRow(name: "Wrist temp", insight: wrist, valueText: wristText),
            VitalRow(name: "Oxygen", insight: oxygen, valueText: "\(Int((oxygen.latest ?? 0).rounded())) %"),
            VitalRow(name: "Sleep", insight: sleep, valueText: "\(sleepMinutes / 60)h \(String(format: "%02d", sleepMinutes % 60))"),
        ]
    }

    private var lastNightCard: some View {
        let rows = vitalRows
        let measured = rows.filter { $0.insight.latest != nil && $0.insight.range != nil }
        let within = measured.filter { row in
            guard let value = row.insight.latest, let range = row.insight.range else { return false }
            return range.contains(value)
        }.count
        let headline: String
        if measured.isEmpty { headline = "Your normal ranges appear after a few nights of data." }
        else if within == measured.count { headline = "All \(measured.count) within your normal range." }
        else { headline = "\(within) of \(measured.count) within your normal range." }
        return NavigationLink(value: RDHealthRoute.sleep) { RDCard {
            HStack(alignment: .firstTextBaseline) {
                Text("Last night").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Spacer()
                Text("vs your 60-day range").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            Text(headline).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            VStack(spacing: 2) {
                ForEach(rows) { row in
                    RDRangeDotRow(name: row.name, valueText: row.valueText, value: row.insight.latest, range: row.insight.range)
                }
            }
            RDDetailHint(text: "Sleep stages and bedtimes")
        } }
        .buttonStyle(.plain)
    }

    /// Steps, distance, energy (active, resting, total), exercise and flights, each opening
    /// its own detail screen.
    private var activityCard: some View {
        let summary = model.summary
        let total = summary.activeEnergyKcal + summary.basalEnergyKcal
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RDSpacing.md), count: 2), spacing: RDSpacing.md) {
            activityCell(title: "Steps", value: summary.steps.formatted(.number.precision(.fractionLength(0))), metric: .steps)
            activityCell(title: "Distance", value: todayActivity.distanceKm.formatted(.number.precision(.fractionLength(1))) + " km", metric: .distance)
            activityCell(title: "Active energy", value: "\(Int(summary.activeEnergyKcal)) kcal", metric: .activeEnergy)
            activityCell(title: "Resting energy", value: summary.basalEnergyKcal > 0 ? "\(Int(summary.basalEnergyKcal)) kcal" : "—", metric: .restingEnergy)
            activityCell(title: "Total energy", value: total > 0 ? "\(Int(total)) kcal" : "—", metric: .totalEnergy)
            activityCell(title: "Exercise", value: "\(Int(todayActivity.exerciseMinutes)) min", metric: .exerciseMinutes)
            activityCell(title: "Flights climbed", value: "\(Int(todayActivity.flightsClimbed))", metric: .flightsClimbed)
        }
        .task { todayActivity = await model.todayActivity() }
    }

    private func activityCell(title: String, value: String, metric: HealthMetric) -> some View {
        NavigationLink(value: RDHealthRoute.metric(metric)) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(RDFont.caption()).foregroundStyle(RDColor.muted).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(RDColor.inactiveBorder)
                }
                Text(value).font(RDFont.headline()).foregroundStyle(RDColor.ink).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(RDSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var hasNutritionData: Bool {
        model.summary.dietaryEnergyKcal > 0 || model.summary.dietaryWaterMl > 0
    }

    private var nutritionCard: some View {
        NavigationLink(value: RDHealthRoute.metric(.dietaryEnergy)) { RDCard {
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
                Image(systemName: "chevron.right").foregroundStyle(RDColor.muted)
            }
        } }
        .buttonStyle(.plain)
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
                    Text(workout.title).font(RDFont.headline()).foregroundStyle(RDColor.ink).lineLimit(1)
                    Spacer(minLength: RDSpacing.sm)
                    Text("\(Int(workout.effectiveDurationMinutes)) min" + (workout.energyAvailable == false ? "" : " · \(Int(workout.effectiveEnergyKcal)) kcal"))
                        .font(RDFont.bodyBold())
                        .foregroundStyle(RDColor.ink)
                        .lineLimit(1)
                        .fixedSize()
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
