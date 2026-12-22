import Foundation
import SwiftData

extension Food {
    /// A food from a database product that has all its values.
    convenience init?(_ item: DatabaseFood) {
        guard let per100 = item.per100, !item.name.isEmpty else { return nil }
        self.init(
            name: item.name, brand: item.brand, unit: item.unit, per100: per100,
            usualPortion: item.serving ?? 100, barcodes: [item.code], source: item.source
        )
    }
}

extension ModelContext {
    /// The food on this device for a database product. A new one is saved first,
    /// so the next scan or search finds it without internet.
    func food(for item: DatabaseFood) -> Food? {
        let saved = (try? fetch(FetchDescriptor<Food>())) ?? []
        if let known = saved.first(where: { $0.barcodes.contains { Barcode.same($0, item.code) } }) {
            return known
        }
        guard let food = Food(item) else { return nil }
        insert(food)
        try? save()
        return food
    }
}
