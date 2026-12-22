import SwiftData
import SwiftUI

/// Add your own: a new food with its values per 100, or only the calories as a quick estimate.
struct AddYourOwnScreen: View {
    enum Tab: Hashable { case newFood, onlyCalories }

    /// The day and meal to log to. `nil` when a food is only saved, from Foods.
    private let target: (day: Date, meal: MealKind)?
    private let editing: LogEntry?
    /// A scanned code to keep with the new food, so the next scan finds it.
    private let barcode: String?
    /// A database product with values missing. They are filled in here before anything is logged.
    private let prefill: DatabaseFood?
    private let onDone: () -> Void

    @State private var tab: Tab
    @State private var name = ""
    @State private var unit = FoodUnit.gram
    @State private var kcal: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?
    @State private var usualPortion: Double? = 100
    @State private var estimate: Double = 0
    /// Values read from the label that have no field of their own. They are saved with the food.
    @State private var fromLabel: LabelValues?
    @State private var scansLabel = false

    @Environment(\.modelContext) private var context

    /// From Log food: saves the food and adds it to the meal, or logs only calories.
    init(
        tab: Tab, day: Date, meal: MealKind, barcode: String? = nil, prefill: DatabaseFood? = nil,
        onDone: @escaping () -> Void
    ) {
        target = (day, meal)
        editing = nil
        self.barcode = barcode ?? prefill?.code
        self.prefill = prefill
        self.onDone = onDone
        _tab = State(initialValue: tab)
        if let prefill {
            _name = State(initialValue: prefill.name)
            _unit = State(initialValue: prefill.unit)
            _kcal = State(initialValue: prefill.kcal)
            _protein = State(initialValue: prefill.protein)
            _carbs = State(initialValue: prefill.carbs)
            _fat = State(initialValue: prefill.fat)
            _usualPortion = State(initialValue: prefill.serving ?? 100)
        }
    }

    /// From Foods: only saves a new food.
    init(onDone: @escaping () -> Void) {
        target = nil
        editing = nil
        barcode = nil
        prefill = nil
        self.onDone = onDone
        _tab = State(initialValue: .newFood)
    }

    /// Changes an estimate that was logged as calories only.
    init(editing entry: LogEntry, onDone: @escaping () -> Void) {
        target = (entry.day, entry.meal)
        editing = entry
        barcode = nil
        prefill = nil
        self.onDone = onDone
        _tab = State(initialValue: .onlyCalories)
        _estimate = State(initialValue: entry.kcal)
        _protein = State(initialValue: entry.protein > 0 ? entry.protein : nil)
        _carbs = State(initialValue: entry.carbs > 0 ? entry.carbs : nil)
        _fat = State(initialValue: entry.fat > 0 ? entry.fat : nil)
    }

    private var mealName: String { target?.meal.title.lowercased() ?? "" }

    private var canSaveFood: Bool {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, kcal != nil, (usualPortion ?? 0) > 0 else { return false }
        // What the database left open has to be filled in before it is logged.
        return prefill == nil || (protein != nil && carbs != nil && fat != nil)
    }

    var body: some View {
        VPDetailScreen(title: String(localized: "Add your own")) {
            if target != nil && editing == nil && prefill == nil {
                VPSegment(
                    String(localized: "What to add"),
                    options: [
                        .init(value: Tab.newFood, title: String(localized: "New food")),
                        .init(value: Tab.onlyCalories, title: String(localized: "Only calories")),
                    ],
                    selection: $tab
                )
            }
            if tab == .newFood { newFood } else { onlyCalories }
        } bar: {
            if tab == .newFood {
                Button(target == nil ? String(localized: "Save food") : String(localized: "Save and add to \(mealName)"), action: saveFood)
                    .buttonStyle(.vpPrimary)
                    .disabled(!canSaveFood)
            } else {
                Button(editing == nil ? String(localized: "Add to \(mealName)") : String(localized: "Save"), action: saveEstimate)
                    .buttonStyle(.vpPrimary)
                    .disabled(estimate <= 0)
            }
        }
        .navigationDestination(isPresented: $scansLabel) {
            ScanLabelScreen { values in
                take(values)
                scansLabel = false
            }
        }
    }

    @ViewBuilder
    private var newFood: some View {
        if prefill != nil {
            VPNotice(
                title: String(localized: "Some values are missing."),
                message: String(localized: "Open Food Facts does not have them all. Fill in the rest from the label.")
            )
        }
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.s) {
                Text(String(localized: "Name")).vpText(.label, color: VPColor.inkMuted)
                VPTextField(label: String(localized: "Name"), text: $name)
            }
        }
        VPCard(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text(String(localized: "Per 100 \(unit.rawValue)")).vpText(.label, color: VPColor.inkMuted)
                    Spacer()
                    Button { scansLabel = true } label: {
                        Label(String(localized: "Scan label"), systemImage: "text.viewfinder")
                    }
                    .buttonStyle(.vpSecondaryCompact)
                }
                .padding(.vertical, VPSpacing.s)
                VPLine()
                VPValueRow(label: String(localized: "Energy"), value: $kcal, unit: "kcal")
                VPLine()
                VPValueRow(label: VPMacro.protein.title, value: $protein, unit: "g")
                VPLine()
                VPValueRow(label: VPMacro.carbs.title, value: $carbs, unit: "g")
                VPLine()
                VPValueRow(label: VPMacro.fat.title, value: $fat, unit: "g")
            }
            .padding(.horizontal, VPSpacing.m)
        }
        // With values still missing from the database, the check waits until they are all there.
        if let kcal, prefill == nil ? (protein != nil || carbs != nil || fat != nil) : (protein != nil && carbs != nil && fat != nil) {
            macroCheck(kcal: kcal)
        }
        if fromLabel != nil {
            Text(String(localized: "Read from the label. Check the numbers before you save."))
                .vpText(.small, color: VPColor.inkMuted)
                .padding(.horizontal, VPSpacing.xxs)
        }
        VPCard(padding: 0) {
            VStack(spacing: 0) {
                VPValueRow(label: String(localized: "Usual portion"), value: $usualPortion, unit: unit.rawValue)
                VPLine()
                HStack {
                    Text(String(localized: "Measured in")).vpText(.body)
                    Spacer()
                    VPSegment(
                        String(localized: "Unit"),
                        options: FoodUnit.allCases.map { .init(value: $0, title: $0.rawValue) },
                        selection: $unit
                    )
                    .frame(width: 120)
                }
                .frame(minHeight: 56)
            }
            .padding(.horizontal, VPSpacing.m)
        }
        if let barcode {
            Text(String(localized: "Barcode \(barcode) is saved with this food, so the next scan finds it."))
                .vpText(.small, color: VPColor.inkMuted)
                .padding(.horizontal, VPSpacing.xxs)
        }
    }

    /// Says calmly whether macros and energy belong together. It never blocks saving.
    private func macroCheck(kcal: Double) -> some View {
        let p = protein ?? 0, c = carbs ?? 0, f = fat ?? 0
        let fromMacros = MacroEnergyCheck.energy(protein: p, carbs: c, fat: f)
        let matches = MacroEnergyCheck.matches(kcal: kcal, protein: p, carbs: c, fat: f)
        let detail = String(localized: "\(DisplayFormat.whole(p)) g protein, \(DisplayFormat.whole(c)) g carbs and \(DisplayFormat.whole(f)) g fat come to \(DisplayFormat.whole(fromMacros)) kcal.")
        return Group {
            if matches {
                VPCard {
                    (Text(String(localized: "Macros and energy match.")).font(VPTextStyle.bodyStrong.font).foregroundStyle(VPColor.ink)
                        + Text(" " + detail).font(VPTextStyle.body.font).foregroundStyle(VPColor.inkMuted))
                }
            } else {
                VPNotice(title: String(localized: "Check the numbers."), message: detail)
            }
        }
    }

    @ViewBuilder
    private var onlyCalories: some View {
        VPCard {
            VStack(spacing: VPSpacing.m) {
                Text(String(localized: "Calories")).vpText(.label, color: VPColor.inkMuted)
                VPNumberInput(
                    label: String(localized: "Calories"), value: $estimate, range: 0...10000,
                    step: 50, unit: "kcal"
                )
                Text(String(localized: "For a restaurant meal or anything you estimate"))
                    .vpText(.small, color: VPColor.inkMuted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
        VPCard(padding: 0) {
            VStack(spacing: 0) {
                VPValueRow(label: String(localized: "Protein (optional)"), value: $protein, unit: "g")
                VPLine()
                VPValueRow(label: String(localized: "Carbs (optional)"), value: $carbs, unit: "g")
                VPLine()
                VPValueRow(label: String(localized: "Fat (optional)"), value: $fat, unit: "g")
            }
            .padding(.horizontal, VPSpacing.m)
        }
        if editing != nil {
            Button(String(localized: "Remove from this day"), action: removeEstimate).buttonStyle(.vpQuiet)
        }
    }

    /// Fills in what the label gave. What it did not give stays as it was.
    private func take(_ values: LabelValues) {
        kcal = values.kcal ?? kcal
        protein = values.protein ?? protein
        carbs = values.carbs ?? carbs
        fat = values.fat ?? fat
        fromLabel = values
    }

    private func saveFood() {
        guard let kcal, let usualPortion else { return }
        let food = Food(
            name: name.trimmingCharacters(in: .whitespaces), brand: prefill?.brand ?? "", unit: unit,
            per100: Nutrients(
                kcal: kcal, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0,
                saturatedFat: fromLabel?.saturatedFat ?? prefill?.saturatedFat,
                fibre: fromLabel?.fibre ?? prefill?.fibre, salt: fromLabel?.salt ?? prefill?.salt
            ),
            usualPortion: usualPortion, barcodes: barcode.map { [$0] } ?? [],
            source: prefill?.source ?? .own
        )
        context.insert(food)
        if let target {
            context.insert(LogEntry(food: food, amount: usualPortion, day: target.day, meal: target.meal))
        }
        try? context.save()
        onDone()
    }

    private func saveEstimate() {
        let nutrients = Nutrients(kcal: estimate, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0)
        if let editing {
            editing.nutrients = nutrients
        } else if let target {
            context.insert(LogEntry(
                day: target.day, meal: target.meal, name: String(localized: "Only calories"),
                amount: 0, nutrients: nutrients
            ))
        }
        try? context.save()
        onDone()
    }

    private func removeEstimate() {
        if let editing {
            context.delete(editing)
            try? context.save()
        }
        onDone()
    }
}
