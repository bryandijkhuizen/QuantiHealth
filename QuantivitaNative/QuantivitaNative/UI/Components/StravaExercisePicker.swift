import SwiftUI

/// The one reusable Strava-exercise picker used everywhere an exercise is matched to
/// Strava's fixed list (Upload, Sync center, New/edit exercise) — never a plain dropdown.
/// Drop-in field: trigger row + sheet, wired to a raw SNAKE_CASE selection.
struct RDStravaExercisePickerField: View {
    /// The Progressa/Quantivita exercise name this picker is matching, used to rank "Suggested".
    let exerciseName: String
    let muscleGroup: RDMuscleGroup?
    /// Strava's fixed list, raw SNAKE_CASE constants (AppModel.stravaExerciseTypes).
    let options: [String]
    @Binding var selection: String?

    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            HStack {
                Text(selection.map(StravaExerciseCatalog.displayName) ?? "Choose a Strava exercise")
                    .font(RDFont.body())
                    .foregroundStyle(selection == nil ? RDColor.muted : RDColor.ink)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(RDColor.muted)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(rdColor(0xFAFAFC))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(rdColor(0xD8D8DE)))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $presented) {
            StravaExercisePickerSheet(
                exerciseName: exerciseName, muscleGroup: muscleGroup, options: options, selection: $selection
            )
        }
    }
}

struct StravaExercisePickerSheet: View {
    let exerciseName: String
    let muscleGroup: RDMuscleGroup?
    let options: [String]
    @Binding var selection: String?

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var suggested: [String] {
        StravaExerciseCatalog.suggestions(exerciseName: exerciseName, muscleGroup: muscleGroup, from: options)
    }
    private var showsSuggested: Bool { query.isEmpty && !suggested.isEmpty }
    private var grouped: [(group: RDMuscleGroup, items: [String])] {
        let filtered = options.filter { StravaExerciseCatalog.matches(query: query, raw: $0) }
        let byGroup = Dictionary(grouping: filtered, by: StravaExerciseCatalog.muscleGroup(for:))
        return RDMuscleGroup.allCases.compactMap { group in
            let items = (byGroup[group] ?? []).sorted { StravaExerciseCatalog.displayName($0) < StravaExerciseCatalog.displayName($1) }
            return items.isEmpty ? nil : (group, items)
        }
    }
    private var isEmpty: Bool { grouped.isEmpty && !showsSuggested }

    var body: some View {
        NavigationStack {
            List {
                if showsSuggested {
                    Section("Suggested") {
                        ForEach(suggested, id: \.self) { row($0) }
                    }
                }
                ForEach(grouped, id: \.group) { entry in
                    Section(entry.group.title) {
                        ForEach(entry.items, id: \.self) { row($0) }
                    }
                }
                if isEmpty {
                    emptyState
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Search exercises")
            .navigationTitle("Strava exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func row(_ raw: String) -> some View {
        Button {
            selection = raw
            dismiss()
        } label: {
            HStack {
                Text(StravaExerciseCatalog.displayName(raw)).foregroundStyle(RDColor.ink)
                Spacer()
                if selection == raw {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(RDColor.primary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(RDColor.muted)
            Text("No matching exercises").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Text("Try a different search term.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}
