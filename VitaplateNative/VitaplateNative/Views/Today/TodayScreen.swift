import SwiftData
import SwiftUI

/// What Log food needs to know when it opens.
struct LogContext: Identifiable {
    let id = UUID()
    let day: Date
    let meal: MealKind?
}

struct TodayScreen: View {
    @State private var day = Calendar.current.startOfDay(for: .now)

    var body: some View {
        NavigationStack {
            DayView(day: $day)
                // A new day gets its own query.
                .id(day)
        }
    }
}

private struct DayView: View {
    @Binding var day: Date
    @Query private var entries: [LogEntry]
    @Query private var slots: [MealSlot]
    @Query private var plans: [Plan]
    @Query private var foods: [Food]
    @Environment(\.modelContext) private var context

    @State private var logContext: LogContext?
    @State private var editing: LogEntry?
    /// The meal being saved for later, and the name typed for it.
    @State private var saving: MealKind?
    @State private var savedName = ""

    init(day: Binding<Date>) {
        _day = day
        _entries = Query(filter: LogEntry.on(day.wrappedValue), sort: \LogEntry.createdAt)
    }

    private var calendar: Calendar { .current }
    private var isToday: Bool { calendar.isDateInToday(day) }

    private var summary: DaySummary {
        DayRule.summary(
            eaten: entries.map(\.nutrients),
            plan: plans.plan(for: day)?.settings,
            weekday: Weekday(date: day)
        )
    }

    private var meals: [MealKind] {
        MealRule.visible(
            enabled: Set(slots.filter(\.isEnabled).map(\.kind)),
            withFood: Set(entries.map(\.meal))
        )
    }

    private var title: String {
        if isToday { return String(localized: "Today") }
        if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.weekday(.wide))
    }

    var body: some View {
        let firstEmpty = meals.first { meal in !entries.contains { $0.meal == meal } }
        VPScreen(title: title, caption: day.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
            HStack(spacing: VPSpacing.xs) {
                VPIconButton(systemImage: "chevron.left", label: String(localized: "Previous day")) { move(-1) }
                VPIconButton(systemImage: "chevron.right", label: String(localized: "Next day")) { move(1) }
                    .disabled(isToday)
            }
        } content: {
            DaySummaryCard(summary: summary)
            if entries.isEmpty && foods.isEmpty {
                VPNotice(
                    title: String(localized: "Start with your first meal."),
                    message: String(localized: "Tap + at a meal, then search, scan or type what you ate. What you log comes back faster next time.")
                )
            }
            ForEach(meals, id: \.self) { meal in
                MealCard(
                    meal: meal,
                    entries: entries.filter { $0.meal == meal },
                    isHighlighted: meal == firstEmpty,
                    canSave: entries.contains { entry in entry.meal == meal && foods.contains { $0.id == entry.foodID } },
                    onAdd: { logContext = LogContext(day: day, meal: meal) },
                    onOpen: { editing = $0 },
                    onSave: {
                        savedName = meal.title
                        saving = meal
                    }
                )
            }
            NavigationLink {
                MealsScreen(day: day)
            } label: {
                Text(String(localized: "Choose your meals"))
            }
            .buttonStyle(.vpSecondary)
        }
        .sheet(item: $logContext) { context in
            LogFoodSheet(day: context.day, meal: context.meal)
        }
        .sheet(item: $editing) { entry in
            EntryEditor(entry: entry)
        }
        .alert(
            String(localized: "Save as meal"),
            isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } })
        ) {
            TextField(String(localized: "Name"), text: $savedName)
            Button(String(localized: "Save")) { saveMeal() }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "You find it under Foods and log it again in one tap. Estimates and recipes are left out."))
        }
    }

    private func saveMeal() {
        guard let meal = saving, !savedName.trimmingCharacters(in: .whitespaces).isEmpty,
              let saved = SavedMeal(name: savedName, from: entries.filter { $0.meal == meal }, foods: foods)
        else { return }
        context.insert(saved)
        try? context.save()
    }

    private func move(_ days: Int) {
        guard let next = calendar.date(byAdding: .day, value: days, to: day) else { return }
        day = min(calendar.startOfDay(for: next), calendar.startOfDay(for: .now))
    }
}

private struct MealCard: View {
    let meal: MealKind
    let entries: [LogEntry]
    let isHighlighted: Bool
    let canSave: Bool
    let onAdd: () -> Void
    let onOpen: (LogEntry) -> Void
    let onSave: () -> Void

    var body: some View {
        VPCard(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: VPSpacing.s) {
                    Text(meal.title).vpText(.cardTitle).accessibilityAddTraits(.isHeader)
                        // With large text the name keeps its width and the calories wrap.
                        .layoutPriority(1)
                        .contentShape(Rectangle())
                        .contextMenu {
                            if canSave {
                                Button(String(localized: "Save as meal"), systemImage: "square.and.arrow.down", action: onSave)
                            }
                        }
                        .accessibilityAction(named: String(localized: "Save as meal")) { if canSave { onSave() } }
                    Spacer(minLength: VPSpacing.xs)
                    Text(entries.isEmpty
                        ? String(localized: "Nothing logged yet")
                        : vpKcal(entries.map(\.nutrients).total().kcal))
                        .vpText(.small, color: VPColor.inkMuted)
                    VPIconButton(
                        systemImage: "plus",
                        label: String(localized: "Add to \(meal.title.lowercased())"),
                        kind: isHighlighted ? .honey : .raised,
                        action: onAdd
                    )
                }
                .padding(.horizontal, VPSpacing.m)
                .padding(.vertical, VPSpacing.s)
                ForEach(entries) { entry in
                    VPLine().padding(.horizontal, VPSpacing.m)
                    Button { onOpen(entry) } label: {
                        HStack(alignment: .center, spacing: VPSpacing.s) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name).vpText(.body).multilineTextAlignment(.leading)
                                Text(entry.amountText).vpText(.small, color: VPColor.inkMuted)
                            }
                            Spacer(minLength: VPSpacing.xs)
                            Text(DisplayFormat.whole(entry.kcal)).vpText(.bodyStrong)
                        }
                        .padding(.horizontal, VPSpacing.m)
                        .padding(.vertical, VPSpacing.s)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(entry.name), \(entry.amountText), \(vpKcal(entry.kcal))")
                    .accessibilityHint(String(localized: "Change or remove"))
                }
            }
        }
    }
}

extension LogEntry {
    static func on(_ day: Date, calendar: Calendar = .current) -> Predicate<LogEntry> {
        let start = calendar.startOfDay(for: day)
        return #Predicate<LogEntry> { $0.day == start }
    }

    /// Logged as calories only, without a food and an amount.
    var isEstimate: Bool { foodID == nil && recipeID == nil && amount <= 0 }

    /// "4 slices · 140 g", "250 g" or "Estimate".
    var amountText: String {
        if isEstimate { return String(localized: "Estimate") }
        let plain = unit.text(amount)
        return portionName.isEmpty ? plain : "\(portionName) · \(plain)"
    }
}
