import Charts
import SwiftUI

/// Health > Recovery / Trends > Training load (Insights phase 3). Daily load as bars,
/// fitness (42-day) and fatigue (7-day) as lines, form (fitness minus fatigue) below, and
/// the last 7 days against the 42-day base in five plain labels.
struct RDTrainingLoadScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var days = 90
    @State private var workouts: [Workout] = []
    @State private var isLoading = true
    @State private var selectedDate: Date?

    private var points: [TrainingLoadPoint] {
        TrainingLoadMath.history(workouts: workouts, days: days, restingHeartRate: model.summary.restingHeartBpm)
    }

    var body: some View {
        let points = points
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                RDSegmentedControl(options: [(value: 42, title: "6W"), (value: 90, title: "3M"), (value: 180, title: "6M")], selection: $days)
                if isLoading && workouts.isEmpty {
                    RDCard { ProgressView().frame(maxWidth: .infinity) }
                } else if points.allSatisfy({ $0.load == 0 }) {
                    RDCard {
                        Text("No workouts in this period yet. Training load appears after your first workouts.")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                } else {
                    statusCard(points)
                    loadCard(points)
                    formCard(points)
                    weeklyCard(points)
                    explanationCard
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Training load")
        .navigationBarTitleDisplayMode(.large)
        .task(id: days) {
            isLoading = true
            workouts = await model.workoutHistory(days: days + TrainingLoadMath.warmupDays)
            isLoading = false
        }
    }

    private func statusCard(_ points: [TrainingLoadPoint]) -> some View {
        let ratio = TrainingLoadMath.acuteChronicRatio(points)
        let status = ratio.map(TrainingLoadStatus.from(ratio:))
        let last = points.last
        return RDCard {
            HStack(alignment: .firstTextBaseline) {
                Text(status?.rawValue ?? "Building your base").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                Spacer()
                if let ratio {
                    Text(String(format: "%.1f× usual", ratio)).font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                }
            }
            Text(status?.explanation ?? "Fitness needs a few weeks of workouts before the comparison means something.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            if let last {
                HStack(spacing: RDSpacing.lg) {
                    stat("Fitness", Int(last.fitness.rounded()), RDColor.primaryText)
                    stat("Fatigue", Int(last.fatigue.rounded()), RDColor.health)
                    stat("Form", Int(last.form.rounded()), RDColor.ink, suffix: FormZone.from(form: last.form).rawValue)
                }
                .padding(.top, RDSpacing.xs)
            }
        }
    }

    private func stat(_ title: String, _ value: Int, _ color: Color, suffix: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(RDFont.sized(22, .heavy)).foregroundStyle(color)
            Text(suffix.map { "\(title) · \($0)" } ?? title).font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    private func loadCard(_ points: [TrainingLoadPoint]) -> some View {
        let selected = selectedDate.flatMap { date in points.first { Calendar.current.isDate($0.date, inSameDayAs: date) } }
        return RDCard {
            Text("Fitness and fatigue").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            if let selected {
                Text("\(selected.date.formatted(date: .abbreviated, time: .omitted)) · load \(Int(selected.load.rounded())) · fitness \(Int(selected.fitness.rounded())) · fatigue \(Int(selected.fatigue.rounded()))")
                    .font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
            } else {
                Text("Bars are each day's load. Fitness follows the last 6 weeks, fatigue the last week.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            Chart {
                ForEach(points) { point in
                    BarMark(x: .value("Day", point.date, unit: .day), y: .value("Load", point.load))
                        .foregroundStyle(RDColor.muted.opacity(0.3))
                }
                ForEach(points) { point in
                    LineMark(x: .value("Day", point.date, unit: .day), y: .value("Value", point.fitness), series: .value("Line", "Fitness"))
                        .foregroundStyle(RDColor.primaryText)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                }
                ForEach(points) { point in
                    LineMark(x: .value("Day", point.date, unit: .day), y: .value("Value", point.fatigue), series: .value("Line", "Fatigue"))
                        .foregroundStyle(RDColor.health)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                if let selected {
                    RuleMark(x: .value("Selected", selected.date, unit: .day)).foregroundStyle(RDColor.muted.opacity(0.6))
                }
            }
            .chartXSelection(value: $selectedDate)
            .frame(height: 180)
            HStack(spacing: RDSpacing.md) {
                legend(Capsule().fill(RDColor.primary).frame(width: 16, height: 3), "Fitness")
                legend(Capsule().fill(RDColor.health).frame(width: 16, height: 2), "Fatigue")
                legend(Rectangle().fill(RDColor.muted.opacity(0.3)).frame(width: 8, height: 10), "Daily load")
            }
        }
    }

    private func formCard(_ points: [TrainingLoadPoint]) -> some View {
        RDCard {
            Text("Form").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Text("Fitness minus fatigue. Below zero while you build, above zero when you are fresh. Plan hard sessions or races for fresh days.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            Chart {
                if let first = points.first?.date, let last = points.last?.date {
                    RectangleMark(xStart: .value("Start", first), xEnd: .value("End", last), yStart: .value("From", -10.0), yEnd: .value("To", 5.0))
                        .foregroundStyle(RDColor.success.opacity(0.08))
                }
                RuleMark(y: .value("Zero", 0)).foregroundStyle(RDColor.separatorStrong)
                ForEach(points) { point in
                    AreaMark(x: .value("Day", point.date, unit: .day), y: .value("Form", point.form))
                        .foregroundStyle(RDColor.primaryText.opacity(0.25))
                    LineMark(x: .value("Day", point.date, unit: .day), y: .value("Form", point.form))
                        .foregroundStyle(RDColor.primaryText)
                }
            }
            .frame(height: 120)
        }
    }

    private func weeklyCard(_ points: [TrainingLoadPoint]) -> some View {
        let weeks = Array(TrainingLoadMath.weekly(points, workouts: workouts).suffix(12))
        let average = weeks.isEmpty ? 0 : weeks.map(\.load).reduce(0, +) / Double(weeks.count)
        return RDCard {
            Text("Load per week").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Chart {
                ForEach(weeks) { week in
                    BarMark(x: .value("Week", week.weekStart, unit: .weekOfYear), y: .value("Load", week.load))
                        .foregroundStyle(RDColor.training)
                }
                if average > 0 {
                    RuleMark(y: .value("Average", average))
                        .foregroundStyle(RDColor.muted)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .frame(height: 120)
            if let last = weeks.last {
                Text("This week: \(Int(last.load.rounded())) load from \(last.workoutCount) workout\(last.workoutCount == 1 ? "" : "s"). Dashed line is your average week.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var explanationCard: some View {
        RDCard {
            Text("How training load works").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Text("Each workout's load comes from its duration and heart rate, plus a muscular part for strength sessions, the same load that scores your daily strain. The comparison with your usual weeks is context, not a prediction of injury.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func legend<S: View>(_ swatch: S, _ text: String) -> some View {
        HStack(spacing: 4) {
            swatch
            Text(text).font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }
}
