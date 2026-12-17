import Foundation
import SwiftData

extension SyncService {
    /// An in-memory cache holding a few staples and this week's list, so list screens have something to show in previews.
    @MainActor
    static func previewContainer() -> ModelContainer {
        // Previews only: an in-memory store has nothing on disk to fail on.
        let container = try! inMemoryContainer()
        let context = container.mainContext
        let household = Household.sample.id
        let items: [(name: String, category: ItemCategory, keepOnHand: Bool, stock: StockState?, onList: Bool)] = [
            ("Eggs", .dairyEggs, true, .low, true),
            ("Rice", .pantry, true, .out, true),
            ("Black beans", .pantry, true, .in, false),
            ("Olive oil", .pantry, true, .in, false),
            ("Tortillas", .bakery, false, nil, true),
            ("Cheddar", .dairyEggs, false, nil, true),
            ("Avocados", .produce, false, nil, true),
            ("Ground beef", .meatSeafood, false, nil, true)
        ]
        for item in items {
            let row = ItemRow(id: UUID(), householdID: household, canonicalName: item.name, category: item.category,
                              keepOnHand: item.keepOnHand, stockState: item.stock)
            context.insert(CachedItem(row))
            guard item.onList else { continue }
            context.insert(CachedListItem(id: UUID(), householdID: household, itemID: row.id, itemName: item.name,
                                          list: .weekly, urgency: .whenever, source: item.keepOnHand ? .staple : .plan,
                                          note: nil, checkedAt: nil))
        }
        return container
    }
}
