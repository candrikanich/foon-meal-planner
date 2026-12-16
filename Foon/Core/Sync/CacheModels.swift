import Foundation
import SwiftData

// The on-device cache (SwiftData) for the current week and the lists, so store mode works without
// signal. Each pull replaces the household's rows; enum values are stored as their raw strings.

@Model
final class CachedPlan {
    @Attribute(.unique) var id: UUID
    var householdID: UUID
    var weekStart: String
    var approvedAt: Date?
    /// When the pull that wrote this arrived: This Week's "Offline, as of" (#419). Optional and defaulted, so a store from before
    /// opens as it was (an old row reads as pulled at an unknown time).
    var pulledAt: Date?
    var listStale: Bool = false

    init(_ row: PlanRow, pulledAt: Date? = nil) {
        id = row.id
        householdID = row.householdID
        weekStart = row.weekStart.isoString
        approvedAt = row.approvedAt
        self.pulledAt = pulledAt
        listStale = row.listStale ?? false
    }
}

/// Who's home on a cached night, and whether they answered the check-in themselves.
struct CachedAttendance: Codable, Hashable, Sendable {
    let memberID: UUID
    let expected: Bool
    let checkedIn: Bool
}

/// A dinner job handed to someone for one night.
struct CachedJobPick: Codable, Hashable, Sendable {
    let job: String
    let memberID: UUID
}

@Model
final class CachedNight {
    @Attribute(.unique) var id: UUID
    var householdID: UUID
    var planID: UUID
    var date: String
    var effortRaw: String
    var dinnerTime: String?
    var mealID: UUID?
    var mealName: String?
    var quickPickRaw: String?
    var locked: Bool
    /// The family's note on the night (#419). Optional with no default needed, so a store from before it opens as it was.
    /// Each pull replaces the rows, so a note the server cleared (a kid's, when their data goes) is gone at the next sync.
    var note: String?
    /// The rest of what This Week draws offline (#419), all optional or defaulted so an older store opens as it was. Who's home
    /// is what keeps each night's allergy flags right.
    var reason: String?
    var leftoversFrom: UUID?
    var stashItemID: UUID?
    var attendance: [CachedAttendance] = []
    var jobPicks: [CachedJobPick] = []

    init(_ row: NightRow, householdID: UUID) {
        id = row.id
        self.householdID = householdID
        planID = row.planID
        date = row.date.isoString
        effortRaw = row.effort.rawValue
        dinnerTime = row.dinnerTime
        mealID = row.mealID
        mealName = row.mealName
        quickPickRaw = row.quickPick?.rawValue
        locked = row.locked
        note = row.note
        reason = row.reason
        leftoversFrom = row.leftoversFrom
        stashItemID = row.stashItemID
        attendance = row.attendance.map {
            CachedAttendance(memberID: $0.memberID, expected: $0.expected, checkedIn: $0.checkedInAt != nil)
        }
        jobPicks = DinnerJobs.picks(from: row.jobPicks).map { CachedJobPick(job: $0.key.rawValue, memberID: $0.value) }
    }

    var effort: NightEffort { NightEffort(rawValue: effortRaw) ?? .normal }
    var quickPick: QuickPick? { quickPickRaw.flatMap(QuickPick.init(rawValue:)) }
}

@Model
final class CachedListItem {
    @Attribute(.unique) var id: UUID
    var householdID: UUID
    var itemID: UUID
    var itemName: String
    var listRaw: String
    var urgencyRaw: String
    var sourceRaw: String
    var note: String?
    var checkedAt: Date?
    var quantity: String?
    var planID: UUID?
    /// When it went on the list: the server's time once pulled, this phone's for a line added here and not yet pulled.
    var createdAt: Date?
    /// The nights it's for, soonest first. Defaulted so a store from before this opens without a migration step.
    var nights: [ListNightRef] = []

    init(id: UUID, householdID: UUID, itemID: UUID, itemName: String, list: ListKind, urgency: ListUrgency,
         source: ListItemSource, note: String?, checkedAt: Date?, quantity: String? = nil, planID: UUID? = nil,
         createdAt: Date? = nil, nights: [ListNightRef] = []) {
        self.nights = nights.sorted { $0.date < $1.date }
        self.createdAt = createdAt
        self.quantity = quantity
        self.planID = planID
        self.id = id
        self.householdID = householdID
        self.itemID = itemID
        self.itemName = itemName
        listRaw = list.rawValue
        urgencyRaw = urgency.rawValue
        sourceRaw = source.rawValue
        self.note = note
        self.checkedAt = checkedAt
    }

    var list: ListKind { ListKind(rawValue: listRaw) ?? .quick }
    var urgency: ListUrgency {
        get { ListUrgency(rawValue: urgencyRaw) ?? .whenever }
        set { urgencyRaw = newValue.rawValue }
    }
}

@Model
final class CachedItem {
    @Attribute(.unique) var id: UUID
    var householdID: UUID
    var name: String
    var categoryRaw: String
    var keepOnHand: Bool
    var stockStateRaw: String?
    var note: String?

    init(_ row: ItemRow) {
        id = row.id
        householdID = row.householdID
        name = row.canonicalName
        categoryRaw = row.category.rawValue
        keepOnHand = row.keepOnHand
        stockStateRaw = row.stockState?.rawValue
        note = row.note
    }

    var category: ItemCategory { ItemCategory(rawValue: categoryRaw) ?? .other }

    var stockState: StockState? {
        get { stockStateRaw.flatMap(StockState.init(rawValue:)) }
        set { stockStateRaw = newValue?.rawValue }
    }
}

/// A queued offline change. `sequence` preserves the order changes were made in, across relaunches.
@Model
final class PendingChange {
    var sequence: Int
    var householdID: UUID
    var payload: Data
    var attempts: Int
    var createdAt: Date

    init(sequence: Int, householdID: UUID, change: OfflineChange) throws {
        self.sequence = sequence
        self.householdID = householdID
        payload = try JSONEncoder().encode(change)
        attempts = 0
        createdAt = .now
    }

    var change: OfflineChange? { try? JSONDecoder().decode(OfflineChange.self, from: payload) }
}
