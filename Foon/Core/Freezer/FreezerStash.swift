import Foundation
import Supabase

/// One dinner cooked ahead, from `freezer_stash`. Always a library dish, so its allergy flags and sides come with it.
struct FreezerItem: Identifiable, Equatable, Sendable, Decodable {
    enum State: String, Sendable {
        /// In the freezer, ready to offer.
        case `in`
        /// Eaten, or planned on a night (`plannedOn`).
        case used
        /// Tossed. Nothing's deleted; it's just no longer there.
        case archived
    }

    let id: UUID
    let mealID: UUID
    let mealName: String
    let madeOn: CalendarDay
    let state: State
    /// The night it's planned on, while one holds it.
    let plannedOn: CalendarDay?
    /// How many portions are left, when someone said. Nil is "some": it's used up whole, never counted down.
    let portions: Int?

    init(id: UUID, mealID: UUID, mealName: String, madeOn: CalendarDay, state: State, plannedOn: CalendarDay? = nil,
         portions: Int? = nil) {
        (self.id, self.mealID, self.mealName, self.madeOn, self.state, self.plannedOn) = (id, mealID, mealName, madeOn, state, plannedOn)
        self.portions = portions
    }

    private struct MealName: Decodable { let name: String }
    private struct Night: Decodable { let date: CalendarDay }

    private enum CodingKeys: String, CodingKey {
        case id, state, meals, portions
        case mealID = "meal_id"
        case madeOn = "made_on"
        case planNights = "plan_nights"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        mealID = try container.decode(UUID.self, forKey: .mealID)
        madeOn = try container.decode(CalendarDay.self, forKey: .madeOn)
        mealName = try container.decode(MealName.self, forKey: .meals).name
        // A state from a newer app reads as gone: never offered, and the list still loads.
        state = State(rawValue: try container.decode(String.self, forKey: .state)) ?? .archived
        plannedOn = try container.decodeIfPresent([Night].self, forKey: .planNights)?.first?.date
        portions = try container.decodeIfPresent(Int.self, forKey: .portions)
    }
}

/// Reads and writes the freezer. The table takes no direct writes; every change goes through a function that locks the
/// item, so a phone with an old copy can't overwrite another's.
struct FreezerClient: Sendable {
    var items: @Sendable (_ householdID: UUID) async throws -> [FreezerItem]
    var add: @Sendable (_ householdID: UUID, _ mealID: UUID, _ madeOn: CalendarDay, _ portions: Int?) async throws -> Void
    var setState: @Sendable (_ itemID: UUID, _ state: FreezerItem.State) async throws -> Void
    /// "Use one": a portion off, and the last one marks the item used up.
    var usePortion: @Sendable (_ itemID: UUID) async throws -> Void
}

extension FreezerClient {
    static func live(_ client: SupabaseClient) -> FreezerClient {
        FreezerClient(
            items: { householdID in
                try await client.from("freezer_stash")
                    .select("id, meal_id, made_on, state, portions, meals(name), plan_nights(date)")
                    .eq("household_id", value: householdID)
                    .order("made_on")
                    .execute()
                    .value
            },
            add: { householdID, mealID, madeOn, portions in
                try await client.rpc("add_to_freezer", params: AddParams(
                    targetHousehold: householdID, targetMeal: mealID, made: madeOn.isoString, portions: portions
                )).execute()
            },
            setState: { itemID, state in
                try await client.rpc("set_freezer_item", params: [
                    "target_item": itemID.uuidString, "new_state": state.rawValue
                ]).execute()
            },
            usePortion: { itemID in
                try await client.rpc("use_freezer_portion", params: ["target_item": itemID.uuidString]).execute()
            }
        )
    }
}

/// A blank count is left out, not sent as null: the server's default says "some" the same way an older app does.
private struct AddParams: Encodable, Sendable {
    let targetHousehold: UUID
    let targetMeal: UUID
    let made: String
    let portions: Int?

    enum CodingKeys: String, CodingKey {
        case targetHousehold = "target_household"
        case targetMeal = "target_meal"
        case made, portions
    }
}

/// What's offered and what's said about the stash, kept pure. The swap sheet and the tonight poll both read `offers`, so
/// what a poll offers is what Swap offers.
enum FreezerStash {
    /// An item that can go on a night, with the flags to show. Allergies are never a filter: they're flagged, and the
    /// planner decides.
    struct Offer: Equatable, Sendable {
        let item: FreezerItem
        let meal: LibraryMeal
        let flags: [AllergyFlag]
        var uncheckedNote: String? = nil
    }

    /// Oldest first, so nothing gets forgotten at the back. Offered: items still in the freezer, made by that night, of a
    /// dish in rotation and not already in the week. Someone home saying "not for me", or a snooze, skips it, as in Build
    /// my week; a past night is logging what was eaten, so they don't apply there. The repeat window, prep time, rushed
    /// nights and missing equipment don't apply either: it's already cooked. A food rule does, as in a build: it's the
    /// same dish, and the planner can still pick it from their meals.
    static func offers(_ items: [FreezerItem], on night: WeekNight, week: [WeekNight], library: [LibraryMeal],
                       notForMe: [UUID: [UUID: Int]], snoozed: Set<UUID>, allergies: [MemberAllergies],
                       today: CalendarDay, foodRules: [FoodRule] = []) -> [Offer] {
        let meals = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let planned = Set(week.compactMap(\.mealID))
        let home = night.home
        let logging = night.date < today
        let allergyHome = night.allergyHome(allergies)
        let athome = allergies.filter { allergyHome.contains($0.memberID) }
        return items
            .filter { $0.state == .in && $0.madeOn <= night.date && !planned.contains($0.mealID) }
            .sorted { ($0.madeOn, $0.id.uuidString) < ($1.madeOn, $1.id.uuidString) }
            .compactMap { item -> Offer? in
                guard let meal = meals[item.mealID], meal.status.isInRotation else { return nil }
                if !logging {
                    let dislikes = notForMe[meal.id] ?? [:]
                    if snoozed.contains(meal.id) || home.contains(where: { (dislikes[$0] ?? 0) >= 1 }) { return nil }
                    if !FoodRuleMatcher.broken(by: meal, on: night.date, rules: foodRules, library: library).isEmpty {
                        return nil
                    }
                }
                let check = AllergyMatcher.check(meal: meal, library: library, members: athome)
                return Offer(item: item, meal: meal, flags: check.flags, uncheckedNote: check.note)
            }
    }

    /// "4 portions" on a row. No count is "Some portions": someone froze it without counting.
    static func portionsText(_ portions: Int?) -> String {
        switch portions {
        case nil: String(localized: "Some portions", comment: "Freezer stash: nobody counted the portions")
        case 1?: String(localized: "1 portion", comment: "Freezer stash: one portion left")
        case let count?: String(localized: "\(count) portions", comment: "Freezer stash: how many portions are left")
        }
    }

    /// What was typed in the portions field when adding: blank is "some", 1 to 99 is a count (the server's range), and
    /// anything else is wrong, never quietly "some".
    enum PortionsEntry: Equatable {
        case some
        case count(Int)
        case invalid

        init(_ text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                self = .some
            } else if let count = Int(trimmed), (1...99).contains(count) {
                self = .count(count)
            } else {
                self = .invalid
            }
        }

        var portions: Int? {
            if case .count(let count) = self { count } else { nil }
        }

        var isInvalid: Bool { self == .invalid }
    }

    /// "Made Oct 3 · 3 weeks ago". A date ahead of today (a phone whose clock disagrees) gets no age rather than a wrong one.
    static func madeText(_ day: CalendarDay, today: CalendarDay, calendar: Calendar = .current) -> String {
        let date = DayCardText.dateLabel(for: day, calendar: calendar, relativeTo: today)
        guard let age = age(of: day, today: today) else {
            return String(localized: "Made \(date)", comment: "Freezer stash: the date a dish was made")
        }
        return String(localized: "Made \(date) · \(age)", comment: "Freezer stash: the date a dish was made, and how long ago")
    }

    /// The chip on a night planned from the stash.
    static func reason(madeOn: CalendarDay, today: CalendarDay, calendar: Calendar = .current) -> String {
        String(localized: "From the freezer, made \(DayCardText.dateLabel(for: madeOn, calendar: calendar, relativeTo: today))",
               comment: "Reason chip: a dish already cooked and frozen, and the date it was made")
    }

    /// Without the dish there's nothing to check allergies against, and no flag mustn't read as safe.
    static func allergyUnknownNote(for meal: LibraryMeal?, lookup: LibraryLookup) -> String? {
        if lookup == .unread { return AllergyMatcher.offlineNote }
        guard meal == nil, !lookup.isWaiting else { return nil }
        return String(localized: "Couldn't check this one for allergies. Pull down to try again.")
    }

    /// Why an item on the list isn't being offered, when the dish is the reason.
    static func notOfferedNote(for meal: LibraryMeal?) -> String? {
        switch meal?.status {
        case .retired: String(localized: "The family voted this dish out, so Foon won't offer it.")
        case .archived: String(localized: "This dish is archived, so Foon won't offer it.")
        default: nil
        }
    }

    private static func age(of day: CalendarDay, today: CalendarDay) -> String? {
        let days = today.days(since: day)
        return switch days {
        case ..<0: nil
        case 0: String(localized: "today", comment: "Freezer stash: made today")
        case 1: String(localized: "yesterday", comment: "Freezer stash: made yesterday")
        case 2..<14: String(localized: "\(days) days ago", comment: "Freezer stash: how long ago")
        case 14..<60: String(localized: "\(days / 7) weeks ago", comment: "Freezer stash: how long ago")
        default: String(localized: "\(days / 30) months ago", comment: "Freezer stash: how long ago")
        }
    }
}
