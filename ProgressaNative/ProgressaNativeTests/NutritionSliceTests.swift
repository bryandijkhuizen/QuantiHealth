import XCTest
@testable import ProgressaNative

@MainActor
final class NutritionSliceTests: XCTestCase {
    private let session = ProgressaSession(accessToken: "a", refreshToken: "r", userId: "user-a", expiresAt: .distantFuture)

    func testSupplementCacheIsIsolatedPerAccount() throws {
        let store = NutritionStore(directory: temporaryDirectory())
        let supplement = Supplement(
            id: "supp", userId: "user-a", name: "Creatine", unitKind: .mass,
            countUnit: "scoop", perCountGrams: nil, massInputUnit: "g", createdAt: .now
        )
        try store.saveSupplements(SupplementSnapshot(supplements: [supplement], intakes: [:], preferences: [:], savedAt: .now), userId: "user-a")
        XCTAssertEqual(store.loadSupplements(userId: "user-a")?.supplements.count, 1)
        XCTAssertNil(store.loadSupplements(userId: "user-b"))
    }

    func testCountIntakeConvertsToGramsAndRefreshes() async {
        let service = FakeNutritionService()
        let model = NutritionModel(service: service, store: NutritionStore(directory: temporaryDirectory()), reminders: FakeReminderScheduler())
        await model.configure(session: session)
        let supplement = Supplement(
            id: "supp", userId: session.userId, name: "Creatine caps", unitKind: .count,
            countUnit: "capsule", perCountGrams: 0.75, massInputUnit: "g", createdAt: .now
        )
        let success = await model.logIntake(supplement, displayedAmount: 2)
        XCTAssertTrue(success)
        XCTAssertEqual(service.loggedAmount, 1.5, accuracy: 0.001)
    }

    func testSavingEnabledReminderSchedulesAndPersistsPreferences() async {
        let service = FakeNutritionService()
        let scheduler = FakeReminderScheduler()
        let model = NutritionModel(service: service, store: NutritionStore(directory: temporaryDirectory()), reminders: scheduler)
        await model.configure(session: session)
        let supplement = Supplement(id: "supp", userId: session.userId, name: "Vitamin D", unitKind: .mass, countUnit: "tablet", massInputUnit: "mg", createdAt: .now)
        var preferences = SupplementPreferences.defaults(for: supplement.id)
        preferences.reminderEnabled = true; preferences.frequency = .weekly; preferences.weekday = 3

        let success = await model.savePreferences(preferences, for: supplement)

        XCTAssertTrue(success)
        XCTAssertEqual(scheduler.applied?.0, preferences)
        XCTAssertTrue(scheduler.applied?.2 == true)
        XCTAssertEqual(service.savedPreferences, preferences)
    }

    private func temporaryDirectory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true) }
}

private final class FakeNutritionService: NutritionServing {
    var snapshot = SupplementSnapshot(supplements: [], intakes: [:], preferences: [:], savedAt: .now)
    var loggedAmount = 0.0
    var savedPreferences: SupplementPreferences?
    func fetchSupplements(session: ProgressaSession) async throws -> SupplementSnapshot { snapshot }
    func createSupplement(name: String, session: ProgressaSession) async throws -> Supplement { Supplement(id: "new", userId: session.userId, name: name, unitKind: .mass, countUnit: "tablet", massInputUnit: "g", createdAt: .now) }
    func deleteSupplement(id: String, session: ProgressaSession) async throws {}
    func addIntake(supplementId: String, amountGrams: Double, takenAt: Date, session: ProgressaSession) async throws { loggedAmount = amountGrams }
    func deleteIntake(id: String, session: ProgressaSession) async throws {}
    func savePreferences(_ preferences: SupplementPreferences, session: ProgressaSession) async throws { savedPreferences = preferences }
}

private final class FakeReminderScheduler: SupplementReminderScheduling {
    var applied: (SupplementPreferences, String, Bool)?
    func apply(_ preferences: SupplementPreferences, supplementName: String, requestPermission: Bool) async throws { applied = (preferences, supplementName, requestPermission) }
    func cancel(supplementId: String) {}
}
