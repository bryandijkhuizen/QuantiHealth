import SwiftUI

/// AddExercise: search, muscle-group chips, Recent (with last performance), My exercises
/// A–Z, multi-select, "no Strava match yet" warning, button "Add N exercises", "+ New" →
/// editor. Presented as its own sheet/NavigationStack from ActiveWorkout, so SetEntry's
/// per-exercise paging and the "+ New" editor both push within it.
struct RDAddExerciseScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var muscleFilter: String?
    @State private var catalog: [TrainingExerciseOption] = []
    @State private var selected: [TrainingExerciseOption] = []
    @State private var pushSetEntry = false
    @State private var startIndex = 0
    @State private var addedCount = 0

    private var muscles: [String] { Array(Set(catalog.compactMap(\.primaryMuscleName))).sorted() }
    private var recent: [TrainingExerciseOption] {
        let names = model.displayWorkouts
            .filter { $0.progressaDetails != nil }
            .sorted { $0.startTime > $1.startTime }
            .flatMap { $0.progressaDetails?.exercises.map(\.name) ?? [] }
        var seen: Set<String> = []
        var ordered: [TrainingExerciseOption] = []
        for name in names {
            guard !seen.contains(name.lowercased()), let option = catalog.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            seen.insert(name.lowercased())
            ordered.append(option)
            if ordered.count == 6 { break }
        }
        return ordered
    }
    private var filtered: [TrainingExerciseOption] {
        catalog.filter { option in
            (muscleFilter == nil || option.primaryMuscleName == muscleFilter)
            && (query.isEmpty || option.name.localizedCaseInsensitiveContains(query))
        }.sorted { $0.name < $1.name }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    HStack(spacing: RDSpacing.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(RDColor.muted)
                        TextField("Search \(catalog.count) exercises", text: $query).font(RDFont.body())
                    }
                    .padding(.horizontal, 14).frame(height: 48)
                    .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: RDSpacing.sm) {
                            RDFilterChip(title: "All", selected: muscleFilter == nil) { muscleFilter = nil }
                            ForEach(muscles, id: \.self) { muscle in
                                RDFilterChip(title: muscle, selected: muscleFilter == muscle) { muscleFilter = muscle }
                            }
                        }
                    }

                    if model.exerciseSearchUnavailable {
                        RDUnavailableNotice(text: "Exercise search is temporarily unavailable")
                    }
                    if let error = session.error {
                        RDUnavailableNotice(text: error)
                    }
                    if query.isEmpty, muscleFilter == nil, !recent.isEmpty {
                        RDSectionHeader(title: "Recent")
                        RDListCard { ForEach(Array(recent.enumerated()), id: \.element.id) { index, option in
                            if index > 0 { RDRowDivider() }
                            row(option)
                        } }
                    }
                    RDSectionHeader(title: "My exercises · A–Z")
                    RDListCard { ForEach(Array(filtered.enumerated()), id: \.element.id) { index, option in
                        if index > 0 { RDRowDivider() }
                        row(option)
                    } }
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
                .padding(.bottom, selected.isEmpty ? 0 : 110)
            }
            .background(RDColor.background)
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { RDExerciseEditorScreen { created in catalog.append(created); selected.append(created) } } label: {
                        Label("New", systemImage: "plus").font(RDFont.bodyBold())
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !selected.isEmpty {
                    RDBottomActionBar {
                        RDButton(title: "Add \(selected.count) exercise\(selected.count == 1 ? "" : "s")", style: .primary, size: .large) {
                            Task { await addSelected() }
                        }
                    }
                }
            }
            .navigationDestination(isPresented: $pushSetEntry) {
                RDSetEntryScreen(session: session, index: startIndex, total: addedCount) { dismiss() }
            }
            .task { catalog = await model.searchTrainingExercises("") }
        }
    }

    private func row(_ option: TrainingExerciseOption) -> some View {
        let isSelected = selected.contains(option)
        return Button {
            if isSelected { selected.removeAll { $0.id == option.id } } else { selected.append(option) }
        } label: {
            HStack(spacing: RDSpacing.md) {
                ZStack {
                    Circle().fill(isSelected ? RDColor.primary : .clear)
                    if !isSelected { Circle().strokeBorder(RDColor.inactiveBorder, lineWidth: 2) }
                    if isSelected { Image(systemName: "checkmark").font(RDFont.sized(11, .heavy)).foregroundStyle(RDColor.onPrimary) }
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(subtitle(for: option)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
            }
            .padding(.horizontal, RDSpacing.lg)
            .frame(minHeight: 64)
        }
        .buttonStyle(.plain)
    }

    private func subtitle(for option: TrainingExerciseOption) -> String {
        let previous = ActiveWorkoutSession.previousSets(for: option.name, in: model.displayWorkouts).first
        var parts = [option.primaryMuscleName].compactMap { $0 }
        parts.append(previous.map { "last \($0)" } ?? option.weightType.capitalized)
        return parts.joined(separator: " · ")
    }

    private func addSelected() async {
        startIndex = session.exercises.count
        for option in selected { await session.addExercise(option, model: model, history: model.displayWorkouts) }
        addedCount = session.exercises.count - startIndex
        // If every add failed (session.error is already set to say why), there's nothing at
        // startIndex to push to: RDSetEntryScreen indexes session.exercises[index] unchecked,
        // so pushing with an empty range here would be an out-of-bounds crash instead of the
        // error banner above actually being seen.
        guard addedCount > 0 else { return }
        pushSetEntry = true
    }
}
