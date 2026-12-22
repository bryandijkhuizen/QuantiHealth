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
