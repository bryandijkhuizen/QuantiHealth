#if DEBUG
import Foundation
import SwiftData

/// The example day from the design, for previews and for comparing with the PNGs.
/// Start the app with `-VPSampleData`: it then runs on an in-memory store, never on real data.
enum SampleData {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-VPSampleData") }

    @MainActor
    static func fill(_ context: ModelContext, today: Date = .now) throws {
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        try MealSlot.seedIfNeeded(in: context)
        for slot in try context.fetch(FetchDescriptor<MealSlot>()) where slot.kind == .afterLunch {
            slot.isEnabled = true
        }

        func food(_ name: String, _ kcal: Double, _ p: Double, _ c: Double, _ f: Double, portion: Double, portionName: String = "", unit: FoodUnit = .gram, favourite: Bool = false, extras: (Double, Double, Double)? = nil) -> Food {
            let item = Food(
                name: name, unit: unit,
                per100: Nutrients(kcal: kcal, protein: p, carbs: c, fat: f, saturatedFat: extras?.0, fibre: extras?.1, salt: extras?.2),
                usualPortion: portion, usualPortionName: portionName, isFavourite: favourite
            )
            context.insert(item)
            return item
        }

        let skyr = food("Skyr, natural", 63.2, 11, 4, 0.2, portion: 250, favourite: true)
        let oats = food("Oats", 370, 13, 60, 7, portion: 60)
        let blueberries = food("Blueberries", 50, 0.7, 11, 0.3, portion: 100)
        let bread = food("Whole-wheat bread", 240, 11, 40, 3, portion: 35, portionName: "1 slice")
        let gouda = food("Gouda cheese", 370, 23, 0, 31, portion: 20, portionName: "1 slice")
        let chicken = food("Chicken breast slices", 105, 21, 1, 2, portion: 80)
        let peanutButter = food("Peanut butter", 600, 25, 12, 50, portion: 20)
        let banana = food("Banana", 89, 1.1, 20, 0.3, portion: 120, portionName: "1 medium")
        let salmon = food("Salmon fillet", 208, 20, 0, 13.5, portion: 125, portionName: "1 fillet", favourite: true, extras: (3, 0, 0.12))
        let potatoes = food("Potatoes, boiled", 82, 2, 17, 0.1, portion: 250)
        let broccoli = food("Broccoli", 33, 2.8, 4, 0.4, portion: 200)
        let pasta = food("Whole-wheat pasta", 348, 13, 62, 2.5, portion: 100)
        let milk = food("Semi-skimmed milk", 47, 3.4, 4.8, 1.5, portion: 200, unit: .millilitre)
        let oil = food("Olive oil", 820, 0, 0, 91, portion: 10, unit: .millilitre)
        _ = food("Homemade granola", 452, 11, 54, 20, portion: 50, favourite: true)

        let cream = food("Cooking cream", 169, 3, 8, 14, portion: 100, unit: .millilitre)

        let breakfast = SavedMeal(name: "Weekday breakfast", isFavourite: true)
        context.insert(breakfast)
        breakfast.items = [(skyr, 250.0), (oats, 60), (blueberries, 100)].enumerated().map {
            SavedMealItem(food: $1.0, amount: $1.1, position: $0)
        }
        let pastaWithSalmon = Recipe(name: "Pasta with salmon")
        context.insert(pastaWithSalmon)
        pastaWithSalmon.apply(
            name: "Pasta with salmon", servings: 2,
            ingredients: [(pasta, 200), (salmon, 250), (broccoli, 300), (cream, 100)], in: context
        )

        func log(_ food: Food, _ amount: Double, _ meal: MealKind, on day: Date, name: String = "") {
            let entry = LogEntry(food: food, amount: amount, day: day, meal: meal, portionName: name)
            context.insert(entry)
        }

        for (item, amount) in [(salmon, 150.0), (potatoes, 250), (broccoli, 200), (pasta, 100), (milk, 200), (oil, 10)] {
            log(item, amount, .dinner, on: yesterday)
        }
        log(skyr, 250, .breakfast, on: today)
        log(oats, 60, .breakfast, on: today)
        log(blueberries, 100, .breakfast, on: today)
        log(bread, 140, .lunch, on: today, name: "4 slices")
        log(gouda, 40, .lunch, on: today, name: "2 slices")
        log(chicken, 80, .lunch, on: today)
        log(peanutButter, 20, .afterLunch, on: today)
        log(banana, 120, .afterLunch, on: today, name: "1 medium")

        // The rest of the week, as whole days, so Week has something to show. One day is above its maximum.
        for (daysAgo, kcal) in [(6, 2700.0), (5, 2520), (4, 2890), (3, 2580), (2, 2560), (1, 1663)] {
            context.insert(LogEntry(
                day: calendar.date(byAdding: .day, value: -daysAgo, to: today)!, meal: .lunch, name: "Example day",
                amount: 0, nutrients: Nutrients(kcal: kcal, protein: daysAgo == 1 ? 70 : 132, carbs: kcal / 7.6, fat: daysAgo == 1 ? 40 : 80)
            ))
        }

        let settings = PlanSettings(
            restDayMaximum: 2600, trainingExtra: 200,
            trainingDays: [.monday, .tuesday, .wednesday, .friday], proteinGrams: 140, fatGrams: 80
        )
        context.insert(Plan(
            effectiveFrom: calendar.date(byAdding: .day, value: -30, to: today)!, settings: settings,
            goalKind: .buildMuscle, goalWeight: 80, pace: 0.15
        ))
        context.insert(Profile(facts: PersonFacts(weightKg: 77.9, heightCm: 182, birthYear: 1994, sex: .male, activity: .light)))
        try context.save()
    }
}

/// Apple Health as in the design: 28 full days of 2,550 kcal. Start with `-VPSampleHealth`; HealthKit is not touched.
enum SampleHealth {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-VPSampleHealth") }

    static func snapshot(today: Date = .now) -> HealthSnapshot {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: today)
        return HealthSnapshot(
            weightKg: 77.9, weightDate: today, heightCm: 182, birthYear: 1994, sex: .male,
            energyDays: (1...28).compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }
                .map { EnergyDay(date: $0, active: 750, resting: 1800) }
        )
    }
}

/// A connected account with a proposal waiting, without a server. Start with `-VPSampleAccount`;
/// add `-VPSampleAccountOff` to see the card before connecting.
enum SampleAccount {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-VPSampleAccount") }

    private struct Server: VitaplateServing {
        func signIn(identityToken: String, nonce: String) async throws -> AccountSession { AccountSession(accountId: "qv_sample", token: "sample") }
        func proposal(_ session: AccountSession) async throws -> PlanProposal? {
            PlanProposal(
                id: "sample",
                plan: RemotePlan(PlanSettings(
                    restDayMaximum: 2450, trainingExtra: 250, trainingDays: [.monday, .wednesday, .friday, .saturday],
                    proteinGrams: 150, fatGrams: 75
                )),
                reason: "You trained four times a week lately, and your weight went down faster than you planned."
            )
        }
        func send(plan: RemotePlan?, floor: Double?, _ session: AccountSession) async throws {}
        func send(days: [SyncDay], _ session: AccountSession) async throws {}
        func answer(_ proposalID: String, accept: Bool, _ session: AccountSession) async throws {}
        func profile(sending fields: [String: OutgoingField], _ session: AccountSession) async throws -> RemoteProfile {
            // The height as another Vita app set it, so About you shows where it comes from.
            RemoteProfile(fields: ["heightCm": RemoteField(value: "182", updatedAt: Date(timeIntervalSince1970: 1_797_000_000), by: "vitaskate", measuredAt: nil)],
                quantivitaWeightKg: 77.9, quantivitaWeightDate: Date(timeIntervalSince1970: 1_797_000_000),
                quantivitaHeightCm: 182, quantivitaBirthYear: 1994, quantivitaSex: "male"
            )
        }
        func disconnect(_ session: AccountSession) async throws {}
        /// A connection on which nothing happens.
        func events(_ session: AccountSession) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { try await Task.sleep(for: .seconds(3600)); return nil }
        }
    }

    private final class Store: SessionStoring, @unchecked Sendable {
        private var session: AccountSession?
        init(session: AccountSession?) { self.session = session }
        func load() -> AccountSession? { session }
        func save(_ session: AccountSession) { self.session = session }
        func delete() { session = nil }
    }

    @MainActor
    static func account() -> VitaplateAccount {
        let isOff = ProcessInfo.processInfo.arguments.contains("-VPSampleAccountOff")
        let defaults = UserDefaults(suiteName: "VPSampleAccount") ?? .standard
        defaults.removePersistentDomain(forName: "VPSampleAccount")
        return VitaplateAccount(
            server: Server(), store: Store(session: isOff ? nil : AccountSession(accountId: "qv_sample", token: "sample")), defaults: defaults
        )
    }
}
#endif
