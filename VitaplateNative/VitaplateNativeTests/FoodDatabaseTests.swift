import SwiftData
import XCTest
@testable import VitaplateNative

final class BarcodeTests: XCTestCase {
    func testNormalisesToDigits() {
        XCTAssertEqual(Barcode.normalised("8712345678906"), "8712345678906")
        XCTAssertEqual(Barcode.normalised(" 8712 3456 78906 "), "8712345678906")
        XCTAssertEqual(Barcode.normalised("96385074"), "96385074")
    }

    func testUPCGetsALeadingZero() {
        XCTAssertEqual(Barcode.normalised("036000291452"), "0036000291452")
        XCTAssertTrue(Barcode.same("036000291452", "0036000291452"))
    }

    func testRejectsWhatIsNotABarcode() {
        XCTAssertNil(Barcode.normalised(""))
        XCTAssertNil(Barcode.normalised("12345"))
        XCTAssertNil(Barcode.normalised("87123456789o6"))
        XCTAssertFalse(Barcode.same("12345", "12345"))
    }

    func testCheckDigit() {
        XCTAssertTrue(Barcode.hasValidCheckDigit("8712345678906"))
        XCTAssertTrue(Barcode.hasValidCheckDigit("0036000291452"))
        XCTAssertTrue(Barcode.hasValidCheckDigit("96385074"))
        XCTAssertFalse(Barcode.hasValidCheckDigit("8712345678905"))
        XCTAssertFalse(Barcode.hasValidCheckDigit("1234"))
    }
}

final class OpenFoodFactsParserTests: XCTestCase {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    func testReadsACompleteProduct() throws {
        let food = try XCTUnwrap(OpenFoodFactsParser.product(from: data("""
        {"code":"4016241040381","status":"success","product":{"code":"4016241040381","product_name":" Skyr naturel ",
        "brands":"Arla, Arla Foods","product_quantity_unit":"g","serving_quantity":150,"serving_quantity_unit":"g",
        "nutriments":{"energy-kcal_100g":60,"energy-kj_100g":255,"proteins_100g":10,"carbohydrates_100g":4,
        "fat_100g":0.2,"saturated-fat_100g":0.1,"salt_100g":0.13}}}
        """), barcode: "4016241040381"))
        XCTAssertEqual(food.code, "4016241040381")
        XCTAssertEqual(food.name, "Skyr naturel")
        XCTAssertEqual(food.brand, "Arla")
        XCTAssertEqual(food.unit, .gram)
        XCTAssertEqual(food.serving, 150)
        XCTAssertTrue(food.isComplete)
        XCTAssertEqual(food.per100, Nutrients(kcal: 60, protein: 10, carbs: 4, fat: 0.2, saturatedFat: 0.1, fibre: nil, salt: 0.13))
        XCTAssertEqual(food.source, .openFoodFacts)
    }

    func testUnknownProductIsNil() throws {
        let answer = data("""
        {"code":"8712345678906","errors":[{"message":{"id":"product_not_found"}}],
        "result":{"id":"product_not_found"},"status":"failure"}
        """)
        XCTAssertNil(try OpenFoodFactsParser.product(from: answer, barcode: "8712345678906"))
    }

    func testAnAnswerThatIsNotJSONIsAnErrorAndNotAMissingProduct() {
        XCTAssertThrowsError(try OpenFoodFactsParser.product(from: data("<html>Bad gateway</html>"), barcode: "8712345678906")) {
            XCTAssertEqual($0 as? FoodDatabaseError, .unavailable)
        }
        XCTAssertThrowsError(try OpenFoodFactsParser.products(fromSearch: data("{}")))
    }

    func testMissingMacrosMakeAProductIncomplete() throws {
        let food = try XCTUnwrap(OpenFoodFactsParser.product(from: data("""
        {"product":{"code":"8710000000017","product_name":"Crackers","nutriments":{"energy-kcal_100g":410,"fat_100g":9}}}
        """), barcode: "8710000000017"))
        XCTAssertFalse(food.isComplete)
        XCTAssertNil(food.per100)
        XCTAssertEqual(food.kcal, 410)
        XCTAssertNil(food.protein)
    }

    func testEnergyFallsBackToKilojoules() throws {
        let food = try XCTUnwrap(OpenFoodFactsParser.food(from: ["code": "1", "nutriments": ["energy_100g": 1046]], fallbackCode: nil))
        XCTAssertEqual(food.kcal, 250)
    }

    func testReadsNumbersWrittenAsTextAndIgnoresNonsense() throws {
        let food = try XCTUnwrap(OpenFoodFactsParser.food(from: [
            "code": 96385074, "product_name": "Juice", "product_quantity_unit": "ml", "serving_quantity": "200",
            "nutriments": ["energy-kcal_100g": "45", "proteins_100g": "0,5", "carbohydrates_100g": -3, "fat_100g": "?", "sodium_100g": 0.04],
        ], fallbackCode: nil))
        XCTAssertEqual(food.code, "96385074")
        XCTAssertEqual(food.unit, .millilitre)
        XCTAssertEqual(food.serving, 200)
        XCTAssertEqual(food.kcal, 45)
        XCTAssertEqual(food.protein, 0.5)
        XCTAssertNil(food.carbs)
        XCTAssertNil(food.fat)
        XCTAssertEqual(try XCTUnwrap(food.salt), 0.1, accuracy: 0.0001)
    }

    func testSearchKeepsOnlyProductsWithNameAndEnergy() throws {
        let found = try OpenFoodFactsParser.products(fromSearch: data("""
        {"count":3,"page":1,"products":[
        {"code":"1","product_name":"Skyr","nutriments":{"energy-kcal_100g":62.4,"proteins_100g":11,"carbohydrates_100g":4,"fat_100g":0.2}},
        {"code":"2","product_name":"","nutriments":{"energy-kcal_100g":62}},
        {"code":"3","product_name":"No values","nutriments":{}}]}
        """))
        XCTAssertEqual(found.map(\.code), ["1"])
    }

    func testUserAgentNamesAppVersionAndContact() {
        XCTAssertEqual(OpenFoodFacts.userAgent(version: "0.1.0", contact: "hello@example.com"), "Vitaplate/0.1.0 (hello@example.com)")
        XCTAssertEqual(OpenFoodFacts.userAgent(version: "0.1.0", contact: ""), "Vitaplate/0.1.0 (iOS)")
    }

    func testSearchURLAsksOnlyForTheFieldsThatAreUsed() {
        let url = OpenFoodFacts.searchURL(query: "skyr naturel", locale: Locale(identifier: "nl_NL")).absoluteString
        XCTAssertTrue(url.hasPrefix("https://world.openfoodfacts.org/cgi/search.pl?search_terms=skyr%20naturel"))
        XCTAssertTrue(url.contains("lc=nl"))
        XCTAssertTrue(url.contains("cc=nl"))
        XCTAssertTrue(url.contains("fields=code,product_name"))
        XCTAssertEqual(
            OpenFoodFacts.productURL(barcode: "8712345678906").absoluteString,
            "https://world.openfoodfacts.org/api/v3/product/8712345678906?fields=\(OpenFoodFacts.fields)"
        )
    }
}

final class RequestBudgetTests: XCTestCase {
    func testStopsAtTheLimitAndOpensAgainAfterTheWindow() {
        var budget = RequestBudget(limit: 2, window: 60)
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(budget.take(at: start))
        XCTAssertTrue(budget.take(at: start.addingTimeInterval(10)))
        XCTAssertFalse(budget.take(at: start.addingTimeInterval(59)))
        XCTAssertTrue(budget.take(at: start.addingTimeInterval(60)))
        XCTAssertFalse(budget.take(at: start.addingTimeInterval(61)))
    }
}

final class BarcodeLookupTests: XCTestCase {
    private struct Database: FoodDatabase {
        var products: [String: DatabaseFood] = [:]
        var error: FoodDatabaseError?

        func product(barcode: String) async throws -> DatabaseFood? {
            if let error { throw error }
            return products[barcode]
        }

        func search(_ query: String) async throws -> [DatabaseFood] { [] }
    }

    private let skyr = DatabaseFood(code: "4016241040381", name: "Skyr", kcal: 60, protein: 10, carbs: 4, fat: 0.2)

    func testOwnFoodsComeFirstAndNeedNoConnection() async {
        let id = UUID()
        let outcome = await BarcodeLookup.resolve(
            "4016241040381", own: [(UUID(), ["96385074"]), (id, ["8712345678906", "4016241040381"])],
            database: Database(error: .offline)
        )
        XCTAssertEqual(outcome, .own(id))
    }

    func testFindsTheProductInTheDatabase() async {
        let outcome = await BarcodeLookup.resolve("4016241040381", own: [], database: Database(products: [skyr.code: skyr]))
        XCTAssertEqual(outcome, .found(skyr))
    }

    func testUnknownOnlyWhenTheDatabaseAnswered() async {
        let unknown = await BarcodeLookup.resolve("8712345678906", own: [], database: Database())
        XCTAssertEqual(unknown, .unknown)
        let offline = await BarcodeLookup.resolve("8712345678906", own: [], database: Database(error: .offline))
        XCTAssertEqual(offline, .unreachable(.offline))
    }
}

final class FoodStoreTests: XCTestCase {
    @MainActor
    func testADatabaseProductIsSavedOnceAndFoundAgainByBarcode() throws {
        // The container has to stay alive as long as its context is used.
        let container = try VitaplateStore.container(inMemory: true)
        let context = container.mainContext
        let item = DatabaseFood(code: "036000291452", name: "Skyr", brand: "Arla", kcal: 60, protein: 10, carbs: 4, fat: 0.2, serving: 150)
        let food = try XCTUnwrap(context.food(for: item))
        XCTAssertEqual(food.source, .openFoodFacts)
        XCTAssertEqual(food.usualPortion, 150)
        XCTAssertEqual(food.barcodes, ["036000291452"])

        var sameAsEAN = item
        sameAsEAN.code = "0036000291452"
        XCTAssertEqual(context.food(for: sameAsEAN)?.id, food.id)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Food>()).count, 1)
    }

    @MainActor
    func testAnIncompleteProductIsNotSaved() throws {
        // The container has to stay alive as long as its context is used.
        let container = try VitaplateStore.container(inMemory: true)
        let context = container.mainContext
        XCTAssertNil(context.food(for: DatabaseFood(code: "8710000000017", name: "Crackers", kcal: 410)))
        XCTAssertEqual(try context.fetch(FetchDescriptor<Food>()).count, 0)
    }
}
