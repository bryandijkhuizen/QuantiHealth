import Foundation
import SwiftUI

/// A product as a database gives it. Values can be missing: a database is not trusted blindly.
struct DatabaseFood: Hashable, Identifiable, Sendable {
    var code: String
    var name: String
    var brand: String = ""
    var unit: FoodUnit = .gram
    // Per 100 g or ml.
    var kcal: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var saturatedFat: Double?
    var fibre: Double?
    var salt: Double?
    /// One serving in the product's unit, when the database knows it.
    var serving: Double?
    var source: FoodSource = .openFoodFacts

    var id: String { code }

    /// Only a product with a name, energy and all three macros can be logged as it is.
    var isComplete: Bool { per100 != nil && !name.isEmpty }

    var per100: Nutrients? {
        guard let kcal, let protein, let carbs, let fat else { return nil }
        return Nutrients(kcal: kcal, protein: protein, carbs: carbs, fat: fat, saturatedFat: saturatedFat, fibre: fibre, salt: salt)
    }
}

enum FoodDatabaseError: Error, Equatable {
    /// No connection, or no answer in time.
    case offline
    /// The limit of requests per minute is reached.
    case busy
    /// The database answered with an error.
    case unavailable
}

/// A source of products. Open Food Facts is the first one, another can be added behind this.
protocol FoodDatabase: Sendable {
    /// The product with this barcode, or `nil` when the database does not have it.
    func product(barcode: String) async throws -> DatabaseFood?
    func search(_ query: String) async throws -> [DatabaseFood]
}

/// Keeps the number of requests under a limit per time window.
struct RequestBudget: Sendable {
    let limit: Int
    let window: TimeInterval
    private var taken: [Date] = []

    init(limit: Int, window: TimeInterval = 60) {
        self.limit = limit
        self.window = window
    }

    /// Takes one request from the budget. `false` when the window is full.
    mutating func take(at now: Date = .now) -> Bool {
        taken.removeAll { now.timeIntervalSince($0) >= window }
        guard taken.count < limit else { return false }
        taken.append(now)
        return true
    }
}

/// Finds a scanned code: first in your own foods, then in the database.
enum BarcodeLookup {
    enum Outcome: Equatable {
        /// One of your own foods has this code. Works without internet.
        case own(UUID)
        case found(DatabaseFood)
        /// The database answered and does not have the product.
        case unknown
        /// The database could not be asked. This does not say the product is missing.
        case unreachable(FoodDatabaseError)
    }

    static func resolve(
        _ code: String, own: [(id: UUID, barcodes: [String])], database: any FoodDatabase
    ) async -> Outcome {
        if let match = own.first(where: { $0.barcodes.contains { Barcode.same($0, code) } }) {
            return .own(match.id)
        }
        do {
            if let product = try await database.product(barcode: code) { return .found(product) }
            return .unknown
        } catch let error as FoodDatabaseError {
            return .unreachable(error)
        } catch {
            return .unreachable(.unavailable)
        }
    }
}

private struct FoodDatabaseKey: EnvironmentKey {
    static let defaultValue: any FoodDatabase = OpenFoodFacts()
}

extension EnvironmentValues {
    var foodDatabase: any FoodDatabase {
        get { self[FoodDatabaseKey.self] }
        set { self[FoodDatabaseKey.self] = newValue }
    }
}
