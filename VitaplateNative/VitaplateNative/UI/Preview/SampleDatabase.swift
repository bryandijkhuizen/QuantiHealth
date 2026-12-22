#if DEBUG
import Foundation

/// A stand-in for Open Food Facts, to walk through the screens without sending requests.
/// Start the app with `-VPSampleDatabase`.
struct SampleDatabase: FoodDatabase {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-VPSampleDatabase") }

    private static let products = [
        DatabaseFood(code: "4016241040381", name: "Skyr natural", brand: "Example Dairy", kcal: 60, protein: 10, carbs: 4, fat: 0.2, saturatedFat: 0.1, salt: 0.13, serving: 150),
        DatabaseFood(code: "8710000000024", name: "Skyr vanilla", brand: "Example Dairy", kcal: 74, protein: 9.1, carbs: 8, fat: 0.2, serving: 150),
        DatabaseFood(code: "8710000000017", name: "Skyr drink", brand: "Example Dairy", unit: .millilitre, kcal: 52, fat: 0.1),
    ]

    func product(barcode: String) async throws -> DatabaseFood? {
        try await Task.sleep(for: .milliseconds(400))
        // A code that starts with 2 plays 'no connection'.
        if barcode.hasPrefix("2") { throw FoodDatabaseError.offline }
        return Self.products.first { $0.code == barcode }
    }

    func search(_ query: String) async throws -> [DatabaseFood] {
        try await Task.sleep(for: .milliseconds(400))
        if query.lowercased().contains("offline") { throw FoodDatabaseError.offline }
        return Self.products.filter { FoodSearch.matches(query: query, name: $0.name, brand: $0.brand) }
    }
}
#endif
