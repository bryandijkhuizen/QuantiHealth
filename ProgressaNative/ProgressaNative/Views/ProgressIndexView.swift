import SwiftUI

/// The Progress Index, or what it is for someone without Pro.
struct ProgressIndexPage: View {
    @EnvironmentObject private var pro: SubscriptionModel

    var body: some View {
        if pro.isPro { ProgressIndexView() }
        else { AnalysisPage(title: "Progress Index") { ProGate(feature: .progressIndex) { EmptyView() } } }
    }
}

/// The last logged day of every exercise against the first (1.00), per exercise, per muscle group and overall.
struct ProgressIndexView: View {
    @EnvironmentObject private var model: ProgressaModel
    @EnvironmentObject private var analysis: AnalysisModel
    @Environment(\.pgAccent) private var accent
    @State private var from = ""
    @State private var to = ""
    @State private var chosen: Set<String>?
    @State private var choosing = false

    private var chosenKey: String { "progressIndex.exercises.\(analysis.userId ?? "")" }

    var body: some View {
        let all = analysis.index?.exercises ?? []
        let dates = analysis.index?.loggedDates ?? []
        let summary = IndexSummary(all, chosen: chosen, library: analysis.library)
        AnalysisPage(title: "Progress Index") {
            if case let .failed(text) = analysis.indexState {
                AnalysisNotice(kind: .failed(text) { Task { await load() } })
            } else if analysis.index == nil {
                AnalysisNotice(kind: .loading("Calculating your index…"))
            } else {
                if !dates.isEmpty { periodCard(dates) }
                if all.isEmpty {
                    AnalysisNotice(kind: .empty("No weighted working sets in this period."))
                } else if let overall = summary.overall {
                    overallCard(overall, count: summary.exercises.count)
                    if summary.muscleGroups.count > 1 { muscleCard(summary.muscleGroups) }
                    exerciseCard(summary.exercises)
                } else {
                    AnalysisNotice(kind: .empty("None of the exercises you chose were logged in this period."))
                }
            }
        }
        .toolbar {
            Button { choosing = true } label: { Label("Choose exercises", systemImage: "checklist") }.disabled(all.isEmpty)
        }
        .sheet(isPresented: $choosing) {
            ChooseIndexExercisesView(exercises: all, chosen: chosen ?? Set(all.map(\.id))) { save($0.count == all.count ? nil : $0) }
        }
        .refreshable { await load() }
        .task {
            chosen = UserDefaults.standard.stringArray(forKey: chosenKey).map(Set.init)
            await load()
            await analysis.loadLibrary()
        }
    }

    private func load() async {
        await analysis.loadIndex(from: from.isEmpty ? nil : from, to: to.isEmpty ? nil : to)
        if from.isEmpty, let dates = analysis.index?.loggedDates { from = dates.first ?? ""; to = dates.last ?? "" }
    }

    private func save(_ value: Set<String>?) {
        chosen = value
        UserDefaults.standard.set(value.map(Array.init), forKey: chosenKey)
    }

    // MARK: Cards

    private func periodCard(_ dates: [String]) -> some View {
        PGCard {
            picker("From", $from, dates.filter { $0 <= to })
            picker("Through", $to, dates.filter { $0 >= from })
        }
    }

    private func picker(_ title: String, _ value: Binding<String>, _ dates: [String]) -> some View {
        HStack {
            Text(title).font(PGFont.body()).foregroundStyle(PGColor.ink)
            Spacer()
            // Set by the user only, so filling in the first period does not load twice.
            Picker(title, selection: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; Task { await load() } })) {
                ForEach(dates.reversed(), id: \.self) { Text(Self.dayText($0)).tag($0) }
            }
            .labelsHidden()
        }
    }

    private func overallCard(_ overall: Double, count: Int) -> some View {
        PGCard {
            HStack(alignment: .lastTextBaseline) {
                PGStat(label: "Your index", value: overall.formatted(.number.precision(.fractionLength(2))), size: 40)
                VStack(alignment: .trailing, spacing: 2) {
                    change(overall).font(PGFont.headline())
                    Text("\(count) exercise\(count == 1 ? "" : "s")").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                }
            }
            Text("Your last day of each exercise in this period against the first, which counts as 1. Both use the best estimated 1RM of that day.")
                .font(PGFont.caption()).foregroundStyle(PGColor.muted)
        }
    }

    private func muscleCard(_ groups: [IndexSummary.Group]) -> some View {
        PGCard {
            Text("By muscle group").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            ForEach(groups) { group in
                HStack(spacing: PGSpacing.md) {
                    Text(group.name).font(PGFont.captionBold()).foregroundStyle(PGColor.ink).lineLimit(1).minimumScaleFactor(0.8).frame(width: 90, alignment: .leading)
                    GeometryReader { geometry in
                        Capsule().fill(PGColor.surfaceRaised)
                            .overlay(alignment: .leading) { Capsule().fill(accent.color).frame(width: geometry.size.width * min(max(group.index / 2, 0), 1)) }
                    }
                    .frame(height: 8)
                    Text(group.index.formatted(.number.precision(.fractionLength(2)))).font(PGFont.headline()).foregroundStyle(PGColor.ink).frame(width: 48, alignment: .trailing)
                }
                .frame(minHeight: 32)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func exerciseCard(_ rows: [StrengthIndex.Exercise]) -> some View {
        PGCard {
            Text("Exercises").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            ForEach(rows) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                        Text(measurement(row.baseline) + (row.days > 1 ? " → " + measurement(row.current) : "")).font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    }
                    Spacer()
                    if row.days > 1 { change(row.index).font(PGFont.captionBold()) }
                    else { Text("Baseline").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func change(_ index: Double) -> some View {
        let percent = (index - 1) * 100
        return Text("\(percent >= 0 ? "+" : "")\(percent.formatted(.number.precision(.fractionLength(0))))%")
            .foregroundStyle(percent >= 0 ? PGColor.success : PGColor.danger)
    }

    private func measurement(_ set: StrengthIndex.Measurement) -> String {
        "\(model.workoutWeightForDisplay(set.total).formatted(.number.precision(.fractionLength(0...2)))) \(model.workoutWeightUnit) × \(set.reps)"
    }

    /// Logged days come as YYYY-MM-DD.
    static func dayText(_ day: String) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return day }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

private struct ChooseIndexExercisesView: View {
    @Environment(\.dismiss) private var dismiss
    let exercises: [StrengthIndex.Exercise]
    @State var chosen: Set<String>
    let onChange: (Set<String>) -> Void

    var body: some View {
        NavigationStack {
            PGList {
                ForEach(exercises.sorted { $0.name < $1.name }) { exercise in
                    PGChoiceRow(title: exercise.name, isSelected: chosen.contains(exercise.id)) {
                        if chosen.contains(exercise.id) { chosen.remove(exercise.id) } else { chosen.insert(exercise.id) }
                        onChange(chosen)
                    }
                }
            }
            .navigationTitle("Choose exercises").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .environment(\.pgTabBarInset, 0)
    }
}
