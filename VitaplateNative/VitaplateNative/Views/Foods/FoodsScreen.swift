import SwiftData
import SwiftUI

/// Foods: your own foods and your favourites. Tap one to log it.
struct FoodsScreen: View {
    @Query(sort: \Food.name) private var foods: [Food]
    @Environment(\.modelContext) private var context

    @State private var search = ""
    @State private var logging: Food?
    @State private var addsFood = false
    @State private var removing: Food?

    private var found: [Food] {
        foods.filter { FoodSearch.matches(query: search, name: $0.name, brand: $0.brand) }
    }

    var body: some View {
        NavigationStack {
            VPScreen(title: String(localized: "Foods")) {
                Button { addsFood = true } label: {
                    Label(String(localized: "New food"), systemImage: "plus")
                }
                .buttonStyle(.vpSecondaryCompact)
            } content: {
                VPSearchField(prompt: String(localized: "Search your foods"), text: $search)
                if foods.isEmpty {
                    note(String(localized: "No foods yet"), String(localized: "Make a food once and log it in a few taps from then on."))
                } else if found.isEmpty {
                    note(String(localized: "No food found"), String(localized: "Check the spelling, or add it as a new food."))
                } else {
                    section(String(localized: "Your own foods"), found.filter { $0.source == .own })
                    section(String(localized: "Favourites"), found.filter { $0.source != .own && $0.isFavourite })
                }
            }
            .navigationDestination(isPresented: $addsFood) {
                AddYourOwnScreen { addsFood = false }
            }
        }
        .sheet(item: $logging) { food in
            LogOneFoodSheet(food: food)
        }
        .confirmationDialog(
            String(localized: "Delete \(removing?.name ?? "")?"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Delete food"), role: .destructive) {
                if let removing { context.delete(removing) }
                try? context.save()
                removing = nil
            }
        } message: {
            Text(String(localized: "What you already logged stays as it is."))
        }
    }

    private func note(_ title: String, _ message: String) -> some View {
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                Text(title).vpText(.bodyStrong)
                Text(message).vpText(.small, color: VPColor.inkMuted)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [Food]) -> some View {
        if !items.isEmpty {
            VPSectionLabel(text: title)
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, food in
                        if index > 0 { VPLine().padding(.horizontal, VPSpacing.m) }
                        row(food)
                    }
                }
            }
        }
    }

    private func row(_ food: Food) -> some View {
        let portion = food.usualPortionName.isEmpty
            ? food.unit.text(food.usualPortion)
            : "\(food.usualPortionName) · \(food.unit.text(food.usualPortion))"
        let kcal = food.nutrients(for: food.usualPortion).kcal
        return Button { logging = food } label: {
            HStack(spacing: VPSpacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(food.name).vpText(.body).multilineTextAlignment(.leading)
                    Text(portion).vpText(.small, color: VPColor.inkMuted)
                }
                Spacer(minLength: VPSpacing.xs)
                if food.isFavourite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(VPColor.honeyText)
                        .accessibilityLabel(String(localized: "Favourite"))
                }
                Text(DisplayFormat.whole(kcal)).vpText(.bodyStrong)
            }
            .padding(.horizontal, VPSpacing.m)
            .padding(.vertical, VPSpacing.s)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(food.name), \(portion), \(vpKcal(kcal))")
        .accessibilityHint(String(localized: "Log this food"))
        .contextMenu {
            Button(food.isFavourite ? String(localized: "Remove from favourites") : String(localized: "Save as favourite"), systemImage: "star") {
                food.isFavourite.toggle()
            }
            Button(String(localized: "Delete food"), systemImage: "trash", role: .destructive) { removing = food }
        }
    }
}

/// Portion as a sheet, to log one food from Foods to today.
private struct LogOneFoodSheet: View {
    let food: Food
    @Query private var slots: [MealSlot]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PortionScreen(
                food: food, day: Calendar.current.startOfDay(for: .now),
                meal: MealRule.suggested(at: .now, among: slots.filter(\.isEnabled).map(\.kind)),
                lastAmount: nil
            ) { dismiss() }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Cancel")) { dismiss() }
                    }
                }
        }
        .tint(VPColor.honeyText)
        .presentationCornerRadius(VPRadius.sheet)
        .presentationBackground(VPColor.ground)
    }
}
