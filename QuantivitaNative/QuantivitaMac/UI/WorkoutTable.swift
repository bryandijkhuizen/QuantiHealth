import SwiftUI

/// A column of a workout table.
struct WorkoutColumn: Identifiable {
    enum SortKey: Comparable {
        case number(Double), text(String)

        static func < (a: SortKey, b: SortKey) -> Bool {
            switch (a, b) {
            case (.number(let x), .number(let y)): x < y
            case (.text(let x), .text(let y)): x.localizedCaseInsensitiveCompare(y) == .orderedAscending
            case (.number, .text): true
            case (.text, .number): false
            }
        }
    }

    var id: String
    var title: String
    var trailing = false
    /// Takes the room that is left.
    var wide = false
    var showsIcon = false
    /// nil sorts last, whatever the direction.
    var sort: (DashWorkout) -> SortKey?
    /// nil is shown as "No data".
    var text: (DashWorkout) -> String?
}

extension WorkoutColumn {
    static func date(_ fmt: Fmt) -> WorkoutColumn {
        WorkoutColumn(id: "d", title: "Date", sort: { .number(Double($0.day * 1440 + $0.startMinute)) },
                      text: { "\(Fmt.weekday($0.day)) \(fmt.date($0.day))" })
    }

    static let heartRate = WorkoutColumn(id: "hr", title: "Avg heart rate", trailing: true,
                                         sort: { $0.heartRate.map { .number($0) } },
                                         text: { $0.heartRate.map { "\(Fmt.roundInt($0)) bpm" } })
    static let time = WorkoutColumn(id: "sec", title: "Time", trailing: true, sort: { .number($0.seconds) }, text: { Fmt.clock($0.seconds) })
    static let distance = WorkoutColumn(id: "dist", title: "Distance", trailing: true,
                                        sort: { $0.distanceKm.map { .number($0) } },
                                        text: { $0.distanceKm.map { Fmt.num($0, 2) + " km" } })
}

/// A table of workouts. With `sortable`, a click on a column title sorts by it; a second click reverses.
struct WorkoutTable: View {
    var columns: [WorkoutColumn]
    var workouts: [DashWorkout]
    var sortable = true
    /// Rows shown before "Show all".
    var limit = 12
    /// Opens a row. Rows it returns false for are not clickable.
    var opens: ((DashWorkout) -> Bool)?
    var onOpen: ((DashWorkout) -> Void)?

    @State private var sortColumn = "d"
    @State private var ascending = false
    @State private var showAll = false

    private var rows: [DashWorkout] {
        guard sortable, let column = columns.first(where: { $0.id == sortColumn }) else { return workouts }
        return workouts.sorted { a, b in
            switch (column.sort(a), column.sort(b)) {
            case (nil, nil): return a.day > b.day
            case (nil, _): return false
            case (_, nil): return true
            case (let x?, let y?):
                if x == y { return a.day > b.day }
                return ascending ? x < y : y < x
            }
        }
    }

    var body: some View {
        let all = rows, shown = showAll ? all : Array(all.prefix(limit))
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 0) {
                GridRow {
                    ForEach(columns) { column in header(column) }
                }
                ForEach(shown) { w in
                    Rectangle().fill(QV.line).frame(height: 1).gridCellColumns(columns.count)
                    GridRow {
                        ForEach(columns) { column in
                            if let onOpen, opens?(w) ?? true {
                                if column.wide {
                                    // The name is a real button, so Tab and VoiceOver can open the row too.
                                    Button { onOpen(w) } label: { cell(column, w).contentShape(Rectangle()) }
                                        .buttonStyle(.plain)
                                        .accessibilityHint("Opens this workout")
                                } else {
                                    cell(column, w).contentShape(Rectangle()).onTapGesture { onOpen(w) }
                                }
                            } else {
                                cell(column, w)
                            }
                        }
                    }
                }
            }
            if all.count > limit {
                QuietButton(title: showAll ? "Show \(limit)" : "Show all \(all.count)") { showAll.toggle() }
            }
        }
    }

    @ViewBuilder private func header(_ column: WorkoutColumn) -> some View {
        let active = sortable && column.id == sortColumn
        let label = Text(column.title + (active ? (ascending ? " ↑" : " ↓") : ""))
            .font(QVFont.text(12, .medium)).tracking(0.5).textCase(.uppercase)
            .foregroundStyle(active ? QV.ink : QV.muted).lineLimit(1)
            .padding(.bottom, 9)
            .frame(maxWidth: column.wide ? .infinity : nil, alignment: column.trailing ? .trailing : .leading)
            .gridColumnAlignment(column.trailing ? .trailing : .leading)
        if sortable {
            Button {
                if sortColumn == column.id { ascending.toggle() } else { sortColumn = column.id; ascending = false }
            } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .gridColumnAlignment(column.trailing ? .trailing : .leading)
                .accessibilityLabel("Sort by \(column.title)")
        } else {
            label
        }
    }

    private func cell(_ column: WorkoutColumn, _ w: DashWorkout) -> some View {
        HStack(spacing: 8) {
            if column.showsIcon { SportIcon(sport: w.sport, size: 15) }
            if let text = column.text(w) {
                Text(text).foregroundStyle(QV.ink)
            } else {
                Text("No data").foregroundStyle(QV.muted)
            }
            if column.wide, w.isNew {
                Text("New").font(QVFont.text(12, .medium)).foregroundStyle(QV.mint)
            }
        }
        .font(QVFont.text()).lineLimit(1)
        .padding(.vertical, 10)
        .frame(maxWidth: column.wide ? .infinity : nil, alignment: column.trailing ? .trailing : .leading)
    }
}
