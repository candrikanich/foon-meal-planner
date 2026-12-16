import Foundation

// Server rows for the week and the lists, as PostgREST returns them. Raw values match the Postgres enums.

enum ListKind: String, Codable, Sendable { case weekly, quick }
enum ListUrgency: String, Codable, Sendable { case tonight, whenever }
enum ListItemSource: String, Codable, Sendable { case plan, pivot, staple, manual, shared }
enum StockState: String, Codable, Sendable { case `in`, low, out }
enum NightEffort: String, Codable, Sendable { case normal, rushed, full, event }
enum QuickPick: String, Codable, CaseIterable, Sendable {
    case leftovers, takeout
    case eatOut = "eat_out"
    case fendForYourselves = "fend_for_yourselves"
    case freezerRaid = "freezer_raid"
}
/// Mirrors Postgres `item_category`. Household and personal care are the non-food categories.
enum ItemCategory: String, Codable, CaseIterable, Sendable {
    case produce, bakery, pantry, frozen, snacks, beverages, household, other
    case meatSeafood = "meat_seafood"
    case dairyEggs = "dairy_eggs"
    case personalCare = "personal_care"

    /// A category this app version doesn't know yet reads as Other, so a new one never breaks sync.
    init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

struct PlanRow: Decodable, Equatable, Sendable {
    let id: UUID
    let householdID: UUID
    let weekStart: CalendarDay
    let approvedAt: Date?
    /// `plans.list_stale`: nil from an older query, which reads as not stale.
    var listStale: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case householdID = "household_id"
        case weekStart = "week_start"
        case approvedAt = "approved_at"
        case listStale = "list_stale"
    }
}

struct NightRow: Decodable, Equatable, Sendable {
    let id: UUID
    let planID: UUID
    let date: CalendarDay
    let effort: NightEffort
    let dinnerTime: String?
    let mealID: UUID?
    let mealName: String?
    let quickPick: QuickPick?
    let locked: Bool
    /// The family's note on the night (#406). Who wrote it isn't pulled: the app never shows it.
    let note: String?
    /// What This Week draws offline (#419): the rest of what a night holds, as `PlanNightRow` selects it.
    var reason: String? = nil
    var leftoversFrom: UUID? = nil
    var stashItemID: UUID? = nil
    var attendance: [PlanNightRow.Attendance] = []
    var jobPicks: [String: String]? = nil

    enum CodingKeys: String, CodingKey {
        case id, date, effort, locked, note, reason
        case leftoversFrom = "leftovers_from"
        case stashItemID = "stash_item_id"
        case attendance = "night_attendance"
        case jobPicks = "job_picks"
        case planID = "plan_id"
        case dinnerTime = "dinner_time"
        case mealID = "meal_id"
        case quickPick = "quick_pick"
        case meal = "meals"
    }

    private struct EmbeddedMeal: Decodable { let name: String }

    init(id: UUID, planID: UUID, date: CalendarDay, effort: NightEffort, dinnerTime: String?, mealID: UUID?,
         mealName: String?, quickPick: QuickPick?, locked: Bool, note: String? = nil, reason: String? = nil,
         leftoversFrom: UUID? = nil, stashItemID: UUID? = nil, attendance: [PlanNightRow.Attendance] = [],
         jobPicks: [String: String]? = nil) {
        (self.id, self.planID, self.date, self.effort, self.dinnerTime) = (id, planID, date, effort, dinnerTime)
        (self.mealID, self.mealName, self.quickPick, self.locked, self.note) = (mealID, mealName, quickPick, locked, note)
        (self.reason, self.leftoversFrom, self.stashItemID) = (reason, leftoversFrom, stashItemID)
        (self.attendance, self.jobPicks) = (attendance, jobPicks)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        planID = try container.decode(UUID.self, forKey: .planID)
        date = try container.decode(CalendarDay.self, forKey: .date)
        effort = try container.decode(NightEffort.self, forKey: .effort)
        dinnerTime = try container.decodeIfPresent(String.self, forKey: .dinnerTime)
        mealID = try container.decodeIfPresent(UUID.self, forKey: .mealID)
        mealName = try container.decodeIfPresent(EmbeddedMeal.self, forKey: .meal)?.name
        quickPick = try container.decodeIfPresent(QuickPick.self, forKey: .quickPick)
        locked = try container.decode(Bool.self, forKey: .locked)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        leftoversFrom = try container.decodeIfPresent(UUID.self, forKey: .leftoversFrom)
        stashItemID = try container.decodeIfPresent(UUID.self, forKey: .stashItemID)
        attendance = try container.decodeIfPresent([PlanNightRow.Attendance].self, forKey: .attendance) ?? []
        jobPicks = try container.decodeIfPresent([String: String].self, forKey: .jobPicks)
    }
}

struct ListItemRow: Decodable, Equatable, Sendable {
    let id: UUID
    let householdID: UUID
    let itemID: UUID
    let list: ListKind
    let urgency: ListUrgency
    let source: ListItemSource
    let note: String?
    let checkedAt: Date?
    /// The amounts the week's plan calls for ("1 lb + 1 lb").
    var quantity: String? = nil
    /// The week it was written for: a weekly line's plan, or the dish a pivot line was for. Nil on anything added by hand.
    var planID: UUID? = nil
    /// When it went on the list, so store mode can mark what was added during a store run.
    var createdAt: Date? = nil
    /// The nights whose dishes it's for, from the pull's `list_item_nights` embed. Empty on a hand-added line.
    var nights: [ListNightRef] = []

    enum CodingKeys: String, CodingKey {
        case id, list, urgency, source, note, quantity
        case nightLinks = "list_item_nights"
        case planID = "plan_id"
        case createdAt = "created_at"
        case householdID = "household_id"
        case itemID = "item_id"
        case checkedAt = "checked_at"
    }
}

/// A night a list line is for: when it is, and what's planned there now. Meal name is nil for a quick pick or an empty night.
struct ListNightRef: Codable, Hashable, Sendable {
    /// ISO yyyy-MM-dd, which sorts as a date.
    let date: String
    let mealName: String?
}

/// One `list_item_nights` embed element: the night, and its meal when it has one.
private struct ListNightLink: Decodable {
    let night: Night?

    struct Night: Decodable {
        let date: String
        let meal: Meal?

        enum CodingKeys: String, CodingKey {
            case date
            case meal = "meals"
        }
    }

    struct Meal: Decodable { let name: String }

    enum CodingKeys: String, CodingKey { case night = "plan_nights" }
}

extension ListItemRow {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        householdID = try container.decode(UUID.self, forKey: .householdID)
        itemID = try container.decode(UUID.self, forKey: .itemID)
        list = try container.decode(ListKind.self, forKey: .list)
        urgency = try container.decode(ListUrgency.self, forKey: .urgency)
        source = try container.decode(ListItemSource.self, forKey: .source)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        checkedAt = try container.decodeIfPresent(Date.self, forKey: .checkedAt)
        quantity = try container.decodeIfPresent(String.self, forKey: .quantity)
        planID = try container.decodeIfPresent(UUID.self, forKey: .planID)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        let links = try container.decodeIfPresent([ListNightLink].self, forKey: .nightLinks) ?? []
        nights = links.compactMap(\.night).map { ListNightRef(date: $0.date, mealName: $0.meal?.name) }
    }
}

struct ItemRow: Decodable, Equatable, Sendable {
    let id: UUID
    let householdID: UUID
    let canonicalName: String
    let category: ItemCategory
    let keepOnHand: Bool
    let stockState: StockState?
    /// The family's standing preference ("Vanilla, not plain").
    var note: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, category, note
        case householdID = "household_id"
        case canonicalName = "canonical_name"
        case keepOnHand = "keep_on_hand"
        case stockState = "stock_state"
    }
}

/// Everything the device keeps for offline use: the current week, the open lists, and the household's items.
struct SyncSnapshot: Equatable, Sendable {
    var plan: PlanRow?
    var nights: [NightRow]
    var listItems: [ListItemRow]
    var items: [ItemRow]
}
