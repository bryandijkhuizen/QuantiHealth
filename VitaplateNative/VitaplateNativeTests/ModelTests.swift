import SwiftData
import XCTest
@testable import VitaplateNative

@MainActor
final class ModelTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try VitaplateStore.container(inMemory: true)
    }

    override func tearDown() async throws {
        container = nil
    }

    func testSeedsSevenMealSlotsOnce() throws {
        try MealSlot.seedIfNeeded(in: context)
        try MealSlot.seedIfNeeded(in: context)
        let slots = try context.fetch(FetchDescriptor<MealSlot>())
        XCTAssertEqual(slots.count, 7)
        XCTAssertEqual(Set(slots.filter(\.isEnabled).map(\.kind)), [.breakfast, .lunch, .dinner])
    }

    func testHistoryKeepsValuesFromTheMomentOfLogging() throws {
        let skyr = Food(name: "Test skyr", per100: Nutrients(kcal: 63, protein: 11, carbs: 4, fat: 0.2), usualPortion: 250)
        context.insert(skyr)
        let entry = LogEntry(food: skyr, amount: 250, day: .now, meal: .breakfast)
        context.insert(entry)
        try context.save()

        skyr.per100 = Nutrients(kcal: 100, protein: 5, carbs: 10, fat: 3)
        skyr.name = "Changed"
        try context.save()

        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<LogEntry>()).first)
        XCTAssertEqual(stored.kcal, 157.5, accuracy: 0.0001)
        XCTAssertEqual(stored.name, "Test skyr")
        XCTAssertEqual(stored.foodID, skyr.id)
    }

    func testEntryBelongsToStartOfDay() {
        let calendar = Calendar.current
        let afternoon = calendar.date(bySettingHour: 15, minute: 30, second: 0, of: .now)!
        let entry = LogEntry(day: afternoon, meal: .lunch, name: "Estimate", amount: 1, nutrients: Nutrients(kcal: 600, protein: 0, carbs: 0, fat: 0))
        XCTAssertEqual(entry.day, calendar.startOfDay(for: afternoon))
    }

    func testFoodKeepsSeveralBarcodes() throws {
        let food = Food(name: "Test", per100: .zero, barcodes: ["111", "222"])
        context.insert(food)
        try context.save()
        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<Food>()).first)
        XCTAssertEqual(stored.barcodes, ["111", "222"])
        XCTAssertEqual(stored.source, .own)
    }

    func testRecipePerServingAndCascade() throws {
        let pasta = Food(name: "Pasta", per100: Nutrients(kcal: 350, protein: 12, carbs: 70, fat: 2))
        let cream = Food(name: "Cream", unit: .millilitre, per100: Nutrients(kcal: 170, protein: 2, carbs: 4, fat: 15))
        let recipe = Recipe(name: "Test recipe", servings: 2)
        context.insert(pasta)
        context.insert(cream)
        context.insert(recipe)
        recipe.ingredients.append(RecipeIngredient(food: pasta, amount: 200, position: 0))
        recipe.ingredients.append(RecipeIngredient(food: cream, amount: 100, position: 1))
        try context.save()

        XCTAssertEqual(recipe.perServing.kcal, 435, accuracy: 0.0001)
        XCTAssertEqual(recipe.amountPerServing, 150)

        context.delete(recipe)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RecipeIngredient>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Food>()), 2)
    }

    func testNewPlanLeavesOlderDaysAlone() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let lastWeek = calendar.date(byAdding: .day, value: -7, to: today)!
        let old = PlanSettings(restDayMaximum: 2400, trainingExtra: 0, trainingDays: [], proteinGrams: 140, fatGrams: 80)
        let new = PlanSettings(restDayMaximum: 2600, trainingExtra: 200, trainingDays: [.monday, .friday], proteinGrams: 140, fatGrams: 80)
        context.insert(Plan(effectiveFrom: lastWeek, settings: old))
        context.insert(Plan(effectiveFrom: today, settings: new, goalKind: .buildMuscle, goalWeight: 80, pace: 0.15))
        try context.save()

        let plans = try context.fetch(FetchDescriptor<Plan>())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        XCTAssertEqual(plans.plan(for: yesterday)?.restDayMaximum, 2400)
        XCTAssertEqual(plans.plan(for: .now)?.settings, new)
        XCTAssertNil(plans.plan(for: calendar.date(byAdding: .day, value: -30, to: today)!))
    }
}

@MainActor
final class MealStoreTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        container = try VitaplateStore.container(inMemory: true)
    }

    override func tearDown() {
        container = nil
    }

    private func food(_ name: String, kcal: Double, unit: FoodUnit = .gram) -> Food {
        let food = Food(name: name, unit: unit, per100: Nutrients(kcal: kcal, protein: 10, carbs: 20, fat: 5))
        context.insert(food)
        return food
    }

    func testCopyKeepsTheValuesAsLogged() {
        let skyr = food("Skyr", kcal: 60)
        let logged = LogEntry(food: skyr, amount: 250, day: day, meal: .breakfast, portionName: "1 bowl")
        skyr.kcalPer100 = 100
        let next = day.addingTimeInterval(86_400)
        let copy = logged.copy(to: next, meal: .lunch)
        XCTAssertEqual(copy.kcal, 150, accuracy: 0.001)
        XCTAssertEqual(copy.amount, 250)
        XCTAssertEqual(copy.portionName, "1 bowl")
        XCTAssertEqual(copy.foodID, skyr.id)
        XCTAssertEqual(copy.meal, .lunch)
        XCTAssertEqual(copy.day, Calendar.current.startOfDay(for: next))
        XCTAssertNotEqual(copy.id, logged.id)
    }

    func testRecipeServingIsLoggedWithItsValuesNow() {
        let pasta = food("Pasta", kcal: 348)
        let cream = food("Cream", kcal: 169, unit: .millilitre)
        let recipe = Recipe(name: "Old name")
        context.insert(recipe)
        recipe.apply(name: " Pasta with cream ", servings: 2, ingredients: [(pasta, 200), (cream, 100)], in: context)
        XCTAssertEqual(recipe.name, "Pasta with cream")
        XCTAssertEqual(recipe.sortedIngredients.map(\.amount), [200, 100])

        let entry = LogEntry(recipe: recipe, day: day, meal: .dinner)
        XCTAssertEqual(entry.kcal, (696 + 169) / 2, accuracy: 0.001)
        XCTAssertEqual(entry.amount, 150, accuracy: 0.001)
        XCTAssertEqual(entry.recipeID, recipe.id)
        XCTAssertNil(entry.foodID)

        // Changing the recipe later replaces its ingredients and leaves the entry alone.
        recipe.apply(name: "Pasta with cream", servings: 1, ingredients: [(pasta, 100)], in: context)
        XCTAssertEqual(recipe.ingredients.count, 1)
        XCTAssertEqual(recipe.perServing.kcal, 348, accuracy: 0.001)
        XCTAssertEqual(entry.kcal, 432.5, accuracy: 0.001)
    }

    func testRecipeNeedsNameAndAmounts() {
        XCTAssertTrue(RecipeRule.canSave(name: "Soup", amounts: [100]))
        XCTAssertFalse(RecipeRule.canSave(name: "  ", amounts: [100]))
        XCTAssertFalse(RecipeRule.canSave(name: "Soup", amounts: []))
        XCTAssertFalse(RecipeRule.canSave(name: "Soup", amounts: [100, 0]))
    }

    func testSavedMealFromLoggedFoodsAndBack() throws {
        let skyr = food("Skyr, natural", kcal: 60)
        let oats = food("Oats", kcal: 370)
        let logged = [
            LogEntry(food: skyr, amount: 250, day: day, meal: .breakfast, portionName: ""),
            LogEntry(day: day, meal: .breakfast, name: "Estimate", amount: 0, nutrients: Nutrients(kcal: 300, protein: 0, carbs: 0, fat: 0)),
            LogEntry(food: oats, amount: 60, day: day, meal: .breakfast, portionName: ""),
        ]
        let meal = try XCTUnwrap(SavedMeal(name: "Weekday breakfast ", from: logged, foods: [skyr, oats]))
        context.insert(meal)
        XCTAssertEqual(meal.name, "Weekday breakfast")
        XCTAssertEqual(meal.sortedItems.map(\.amount), [250, 60])
        XCTAssertEqual(meal.summary, "Skyr, oats")
        XCTAssertEqual(meal.total.kcal, 150 + 222, accuracy: 0.001)

        let entries = meal.entries(day: day, meal: .lunch)
        XCTAssertEqual(entries.map(\.name), ["Skyr, natural", "Oats"])
        XCTAssertEqual(entries.map(\.kcal).reduce(0, +), 372, accuracy: 0.001)
        XCTAssertTrue(entries.allSatisfy { $0.meal == .lunch })

        // Nothing to save when no entry has a food of your own.
        XCTAssertNil(SavedMeal(name: "Empty", from: [logged[1]], foods: [skyr, oats]))
    }
}
