import SwiftData
import SwiftUI

/// Week: seven days as bars with the maximum of each day, and the averages over the full days.
struct WeekScreen: View {
    /// The last day shown. It starts at today, so the week is the last seven days.
    @State private var end = Calendar.current.startOfDay(for: .now)

    var body: some View {
        NavigationStack {
            WeekView(end: $end)
                // Another week gets its own query.
                .id(end)
        }
    }
}

private struct WeekView: View {
    @Binding var end: Date
    @Query private var entries: [LogEntry]
    @Query private var plans: [Plan]
    @Query private var profiles: [Profile]
    @State private var selected: Date
    @Environment(VitaplateHealthKitService.self) private var health: VitaplateHealthKitService?

    private let start: Date

    init(end: Binding<Date>) {
        _end = end
        let last = end.wrappedValue
        let first = Calendar.current.date(byAdding: .day, value: -6, to: last) ?? last
        start = first
        _selected = State(initialValue: last)
        _entries = Query(filter: #Predicate<LogEntry> { $0.day >= first && $0.day <= last })
    }

    private var calendar: Calendar { .current }
    private var isCurrentWeek: Bool { calendar.isDateInToday(end) }

    private var days: [WeekDay] {
        (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let logged = entries.filter { $0.day == date }.map(\.nutrients)
            let summary = DayRule.summary(eaten: logged, plan: plans.plan(for: date)?.settings, weekday: Weekday(date: date))
            return WeekDay(
                date: date, eaten: logged.isEmpty ? nil : summary.eaten, maximum: summary.maximum,
                targets: summary.targets, isTrainingDay: summary.isTrainingDay, isToday: calendar.isDateInToday(date)
            )
        }
    }

    private var caption: String {
        let sameMonth = calendar.component(.month, from: start) == calendar.component(.month, from: end)
        let first = sameMonth ? start.formatted(.dateTime.day()) : start.formatted(.dateTime.day().month(.wide))
        return "\(first) – \(end.formatted(.dateTime.day().month(.wide)))"
    }

    var body: some View {
        let days = days
        let summary = WeekRule.summary(days)
        VPScreen(title: String(localized: "Week"), caption: caption) {
            HStack(spacing: VPSpacing.xs) {
                VPIconButton(systemImage: "chevron.left", label: String(localized: "Previous week")) { move(-7) }
                VPIconButton(systemImage: "chevron.right", label: String(localized: "Next week")) { move(7) }
                    .disabled(isCurrentWeek)
            }
        } content: {
            chartCard(days)
            averagesCard(summary)
            macrosCard(summary, hasToday: days.contains(where: \.isToday))
        }
    }

    private func move(_ value: Int) {
        guard let next = calendar.date(byAdding: .day, value: value, to: end) else { return }
        end = min(next, calendar.startOfDay(for: .now))
    }

    // MARK: Chart

    private func chartCard(_ days: [WeekDay]) -> some View {
        let day = days.first { $0.date == selected } ?? days[days.count - 1]
        let top = WeekRule.chartTop(days)
        var heading = [day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))]
        if day.isToday { heading.append(String(localized: "Today")) }
        if day.isTrainingDay { heading.append(String(localized: "Training")) }
        return VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.s) {
                VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                    Text(heading.joined(separator: " · ").uppercased()).vpText(.label, color: VPColor.inkMuted)
                    HStack(alignment: .firstTextBaseline, spacing: VPSpacing.xxs) {
                        Text(DisplayFormat.whole(day.eaten?.kcal ?? 0)).vpText(.metricInput)
                        Text("kcal").vpText(.cardTitle, color: VPColor.inkMuted)
                    }
                    Text(status(day)).vpText(.body, color: VPColor.inkMuted)
                }
                .accessibilityElement(children: .combine)
                HStack(alignment: .bottom, spacing: VPSpacing.xs) {
                    ForEach(days, id: \.date) { item in
                        column(item, top: top, isSelected: item.date == day.date)
                    }
                }
                .padding(.top, VPSpacing.s)
                if days.contains(where: { $0.maximum != nil }) {
                    HStack(spacing: VPSpacing.xs) {
                        Capsule().fill(VPColor.ink).frame(width: 20, height: 2).accessibilityHidden(true)
                        Text(String(localized: "Maximum of that day, higher when you train"))
                            .vpText(.small, color: VPColor.inkMuted)
                    }
                    if days.contains(where: { $0.over != nil }) {
                        HStack(spacing: VPSpacing.xs) {
                            RoundedRectangle(cornerRadius: 2).fill(VPColor.ink).frame(width: 20, height: 6).accessibilityHidden(true)
                            Text(String(localized: "What came above your maximum"))
                                .vpText(.small, color: VPColor.inkMuted)
                        }
                    }
                }
            }
        }
    }

    private func status(_ day: WeekDay) -> String {
        guard let eaten = day.eaten else { return String(localized: "Nothing logged") }
        guard let maximum = day.maximum else { return String(localized: "No plan on this day") }
        if let over = day.over { return String(localized: "\(DisplayFormat.whole(over)) kcal over your maximum") }
        let left = maximum - eaten.kcal
        return day.isToday
            ? String(localized: "\(DisplayFormat.whole(left)) kcal left")
            : String(localized: "\(DisplayFormat.whole(left)) kcal below your maximum")
    }

    private func column(_ day: WeekDay, top: Double, isSelected: Bool) -> some View {
        let height: CGFloat = 180
        func y(_ kcal: Double) -> CGFloat { top > 0 ? height * kcal / top : 0 }
        let eaten = day.eaten?.kcal ?? 0
        let within = min(eaten, day.maximum ?? eaten)
        return Button { selected = day.date } label: {
            VStack(spacing: VPSpacing.xs) {
                ZStack(alignment: .bottom) {
                    Color.clear.frame(height: height + 8)
                    VStack(spacing: 0) {
                        if let over = day.over {
                            // Above the maximum is drawn in the ink color: only a number, not a mistake.
                            UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6)
                                .fill(VPColor.ink)
                                .frame(height: max(y(over), 4))
                        }
                        UnevenRoundedRectangle(
                            topLeadingRadius: day.over == nil ? 6 : 0, bottomLeadingRadius: 6,
                            bottomTrailingRadius: 6, topTrailingRadius: day.over == nil ? 6 : 0
                        )
                        .fill(isSelected ? VPColor.honey : VPColor.honeyData.opacity(0.45))
                        .frame(height: eaten > 0 ? max(y(within), 4) : 0)
                    }
                    .padding(.horizontal, 3)
                    if let maximum = day.maximum {
                        Capsule().fill(VPColor.ink).frame(height: 2).offset(y: -y(maximum))
                    }
                }
                Text(day.date.formatted(.dateTime.weekday(.abbreviated)))
                    .vpText(isSelected ? .bodyStrong : .small, color: isSelected ? VPColor.ink : VPColor.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(day.eaten == nil ? status(day) : "\(vpKcal(eaten)), \(status(day))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Averages

    private func averagesCard(_ summary: WeekSummary) -> some View {
        // This week as Apple Health measured it, otherwise the usual burn.
        let week = ExpenditureRule.average(health?.snapshot.energyDays ?? [], from: start, through: end)
        let usual = profiles.first.map { health.expenditure(for: $0.facts) }
        let burned = week ?? usual?.kcal
        let source: String
        if week != nil {
            source = String(localized: "From Apple Health")
        } else if case .measured = usual {
            source = String(localized: "Your average in Apple Health")
        } else {
            source = String(localized: "Estimate from your details")
        }
        return VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.m) {
                HStack(alignment: .top, spacing: VPSpacing.m) {
                    figure(
                        String(localized: "Average eaten"), summary.averageEaten?.kcal,
                        summary.belowMaximum.map { below in
                            below >= 0
                                ? String(localized: "\(DisplayFormat.whole(below)) below your maximum")
                                : String(localized: "\(DisplayFormat.whole(-below)) above your maximum")
                        } ?? (summary.fullDays == 0 ? String(localized: "No full days yet") : "")
                    )
                    figure(
                        String(localized: "Average burned"), burned,
                        burned == nil ? String(localized: "Add your details in Plan") : source
                    )
                }
                if let eaten = summary.averageEaten?.kcal, let burned {
                    VPLine()
                    balance(eaten.rounded() - burned.rounded())
                }
            }
        }
    }

    private func figure(_ title: String, _ value: Double?, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: VPSpacing.xxs) {
            Text(title.uppercased()).vpText(.label, color: VPColor.inkMuted)
            Text(value.map { DisplayFormat.whole($0) } ?? "–").vpText(.metricMedium)
            if !detail.isEmpty { Text(detail).vpText(.small, color: VPColor.inkMuted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func balance(_ difference: Double) -> some View {
        let kind = plans.plan(for: end)?.goalKind
        let fits = kind.map { WeekRule.fitsGoal($0, eatenMinusBurned: difference) } ?? false
        let amount = Text(String(localized: "\(DisplayFormat.whole(abs(difference))) kcal a day \(difference >= 0 ? String(localized: "more") : String(localized: "less"))"))
            .font(VPTextStyle.bodyStrong.font).foregroundStyle(VPColor.ink)
        var closing = ""
        if fits, let kind {
            switch kind {
            case .buildMuscle: closing = " " + String(localized: "That fits building muscle.")
            case .loseWeight: closing = " " + String(localized: "That fits losing weight.")
            case .maintain: closing = " " + String(localized: "That fits keeping your weight.")
            }
        }
        return (Text(String(localized: "You ate")) + Text(" ") + amount + Text(" ") + Text(String(localized: "than you burned.")) + Text(closing))
            .font(VPTextStyle.body.font)
            .foregroundStyle(VPColor.inkMuted)
    }

    private func macrosCard(_ summary: WeekSummary, hasToday: Bool) -> some View {
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.m) {
                Text(String(localized: "Macros, daily average")).vpText(.cardTitle)
                if let eaten = summary.averageEaten {
                    macro(.protein, eaten.protein, summary.averageTargets?.protein)
                    macro(.carbs, eaten.carbs, summary.averageTargets?.carbs)
                    macro(.fat, eaten.fat, summary.averageTargets?.fat)
                }
                Text(summary.fullDays == 0
                    ? String(localized: "Averages appear after your first full day of logging.")
                    : hasToday
                        ? String(localized: "Averages count full days only, so today is left out.")
                        : String(localized: "Averages count the days you logged."))
                    .vpText(.small, color: VPColor.inkMuted)
            }
        }
    }

    private func macro(_ macro: VPMacro, _ value: Double, _ target: Double?) -> some View {
        VStack(spacing: VPSpacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(macro.title).vpText(.bodyStrong)
                Spacer()
                Text(DisplayFormat.whole(value)).vpText(.metric)
                Text(target.map { "/ \(DisplayFormat.whole($0)) g" } ?? "g").vpText(.body, color: VPColor.inkMuted)
            }
            .accessibilityHidden(true)
            VPBar(
                value: value, total: target ?? max(value, 1), label: macro.title,
                valueText: target.map { String(localized: "\(DisplayFormat.whole(value)) of \(DisplayFormat.whole($0)) grams") }
                    ?? String(localized: "\(DisplayFormat.whole(value)) grams")
            )
        }
    }
}
