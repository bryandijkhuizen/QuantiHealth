import SwiftUI

/// Progress Index, shared by both Health and Training mode's "Index" tab
/// (docs/design/screens/ProgressIndex.dc.html). The mockup's index number, muscle-group bars
/// and PR badges are explicitly layout-only placeholders per DESIGN_HANDOFF.md #15 — this
/// wires in the real calculation from StrengthIndexView's data layer instead:
/// AppModel.progressIndex(from:to:), the same per-exercise exercise/baseline/current/index
/// shape, joined with the training exercise catalog (for primaryMuscleName) to get a real
/// "by muscle group" breakdown, which the old StrengthIndexView never had either.
struct RDProgressIndexScreen: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage private var chosen: Data
    @State private var choosing = false
    @State private var catalog: [TrainingExerciseOption] = []
    @State private var dates: [String] = []
    @State private var from = ""
    @State private var to = ""
    @State private var rows: [StrengthIndex.Exercise] = []
    @State private var error: String?
    @State private var loading = true
    @State private var retry = 0

    init() { _chosen = AppStorage(wrappedValue: Data(), "progressIndex.exercises") }

    private var selected: Set<String>? { try? JSONDecoder().decode(Set<String>.self, from: chosen) }
    private var visibleRows: [StrengthIndex.Exercise] {
        guard let selected else { return rows }
        return rows.filter { selected.contains($0.id) }
    }
    private var overallIndex: Double? {
        visibleRows.isEmpty ? nil : visibleRows.map(\.index).reduce(0, +) / Double(visibleRows.count)
    }
    private func muscleName(for exercise: StrengthIndex.Exercise) -> String {
        catalog.first(where: { $0.id == exercise.id })?.primaryMuscleName
            ?? catalog.first(where: { $0.name.caseInsensitiveCompare(exercise.name) == .orderedSame })?.primaryMuscleName
            ?? "Other"
    }
    private var byMuscleGroup: [(name: String, index: Double)] {
        let groups = Dictionary(grouping: visibleRows, by: muscleName(for:))
        return groups.map { name, exercises in (name: name, index: exercises.map(\.index).reduce(0, +) / Double(exercises.count)) }
            .sorted { $0.index > $1.index }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                HStack {
                    Spacer()
                    Button("Exercises", systemImage: "list.bullet") { choosing = true }
                        .disabled(catalog.isEmpty)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(RDColor.primary)
                }
                .padding(.top, RDSpacing.xs)

                if !dates.isEmpty {
                    RDCard {
                        HStack {
                            Picker("From", selection: $from) {
                                ForEach(dates.filter { $0 <= to }, id: \.self) { Text($0).tag($0) }
                            }
                            Picker("Through", selection: $to) {
                                ForEach(dates.filter { $0 >= from }, id: \.self) { Text($0).tag($0) }
                            }
                        }
                        .tint(RDColor.ink)
                    }
                }

                NavigationLink(value: RDTrainingRoute.performance) {
                    RDInsightLinkCard(title: "Performance", subtitle: "Fastest times, power curve and efficiency for runs and rides", systemImage: "speedometer")
                }
                .buttonStyle(.plain)

                if loading {
                    ProgressView().padding(.top, RDSpacing.xl)
                } else if let error {
                    RDCard { Text(error).foregroundStyle(RDColor.muted); RDButton(title: "Retry", style: .outline, size: .medium) { retry += 1 } }
                } else if visibleRows.isEmpty {
                    RDCard { Text("No weighted working sets in this period.").foregroundStyle(RDColor.muted) }
                } else {
                    indexCard
                    NavigationLink(value: RDTrainingRoute.strengthProgress) {
                        RDCard {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Strength progress").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                    Text("Estimated 1RM per exercise and sets per muscle group").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(RDColor.muted)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    if byMuscleGroup.count > 1 {
                        RDSectionHeader(title: "By muscle group")
                        muscleGroupCard
                    }
                    RDSectionHeader(title: "Exercises")
                    exercisesCard
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 110)
            .rdReportScrollOffset()
        }
        .coordinateSpace(name: "rdScroll")
        .background(RDColor.background)
        .sheet(isPresented: $choosing) { chooseExercisesSheet }
        .task { catalog = await model.searchTrainingExercises("") }
        .task(id: "\(from)|\(to)|\(retry)|\(model.progressaConnected)") { await load() }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            let result = try await model.progressIndex(from: from.isEmpty ? nil : from, to: to.isEmpty ? nil : to)
            dates = result.loggedDates
            if from.isEmpty { from = dates.first ?? ""; to = dates.last ?? "" }
            rows = result.exercises
            loading = false
        } catch is CancellationError {} catch { self.error = error.localizedDescription; loading = false }
    }

    private var indexCard: some View {
        RDCard {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your index").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Text(overallIndex?.formatted(.number.precision(.fractionLength(2))) ?? "—").font(.system(size: 36, weight: .heavy)).foregroundStyle(RDColor.ink)
                }
                Spacer()
                if let overallIndex {
                    let change = (overallIndex - 1) * 100
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(change >= 0 ? "+" : "")\(change.formatted(.number.precision(.fractionLength(0)))) %")
                            .font(RDFont.bodyBold()).foregroundStyle(change >= 0 ? RDColor.success : RDColor.destructive)
                        Text("\(visibleRows.count) exercises").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
            }
        }
    }

    private var muscleGroupCard: some View {
        RDListCard {
            ForEach(Array(byMuscleGroup.enumerated()), id: \.offset) { index, group in
                if index > 0 { RDRowDivider() }
                HStack(spacing: RDSpacing.md) {
                    Text(group.name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink).frame(width: 90, alignment: .leading)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 4).fill(RDColor.separator)
                            .overlay(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 4).fill(RDColor.primary)
                                    .frame(width: geo.size.width * min(group.index / 2, 1))
                            }
                    }.frame(height: 8)
                    Text(group.index.formatted(.number.precision(.fractionLength(2)))).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink).frame(width: 48, alignment: .trailing)
                }
                .padding(.horizontal, RDSpacing.lg)
                .frame(minHeight: 48)
            }
        }
    }

    private var exercisesCard: some View {
        RDListCard {
            ForEach(Array(visibleRows.sorted { $0.index > $1.index }.enumerated()), id: \.element.id) { index, row in
                if index > 0 { RDRowDivider() }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text(measurement(row.baseline) + (row.days > 1 ? " → " + measurement(row.current) : "")).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer()
                    if row.days > 1 {
                        let change = (row.index - 1) * 100
                        Text("\(change >= 0 ? "+" : "")\(change.formatted(.number.precision(.fractionLength(0))))%")
                            .font(RDFont.captionBold()).foregroundStyle(change >= 0 ? RDColor.success : RDColor.destructive)
                    } else {
                        Text("Baseline").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
                .padding(.horizontal, RDSpacing.lg)
                .frame(minHeight: 56)
            }
        }
    }

    private func measurement(_ set: StrengthIndex.Measurement) -> String {
        "\(set.total.formatted()) kg × \(set.reps)"
    }

    private var chooseExercisesSheet: some View {
        NavigationStack {
            List(rows) { exercise in
                let selection = selected ?? Set(rows.map(\.id))
                Button {
                    var next = selection
                    if next.contains(exercise.id) { next.remove(exercise.id) } else { next.insert(exercise.id) }
                    if let data = try? JSONEncoder().encode(next) { chosen = data }
                } label: {
                    HStack {
                        Text(exercise.name)
                        Spacer()
                        if selection.contains(exercise.id) { Image(systemName: "checkmark") }
                    }
                }
            }
            .navigationTitle("Choose exercises")
            .toolbar { Button("Done") { choosing = false } }
        }
    }
}
