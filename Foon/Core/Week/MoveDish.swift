import Foundation

/// Move to another night (docs/spec.md → Moving a dish, #407): a dish goes to another night of this week in one step. An
/// empty night just takes it; a night with a dinner trades places with it. The lock, chip, freezer item, leftovers night,
/// list lines and request all go with the dish, which the server does in one write (`move_dish`). What's here is which
/// nights to offer and why the rest can't be chosen. The server asks all of it again under a lock.
enum MoveDish {
    /// Why a night can't take the dish, in the order the sheet words it.
    enum Blocker: Equatable, Sendable {
        case past
        case logged
        case event
        case locked
        case away
        /// A leftovers night follows its dish; the dish is what moves.
        case leftoversNight
        /// The dish being moved has its leftovers on this day, so it can't go on or past it.
        case leftoversFirst(CalendarDay)
        /// That night's own dish has its leftovers on this day, and would land on or past it.
        case theirLeftoversFirst(CalendarDay)
        case sameDinner
    }

    /// One night of the week in the sheet, with why it can't be chosen if it can't.
    struct Option: Identifiable, Equatable, Sendable {
        let night: WeekNight
        let blocker: Blocker?
        var id: UUID { night.id }
        /// Choosing it trades two dinners, not just moves one.
        var isTrade: Bool { night.isPlanned }
    }

    /// Whether this night's dinner can be moved at all: something planned, tonight or later, not eaten yet, not a
    /// leftovers night or an event.
    static func canMove(_ night: WeekNight, today: CalendarDay, away: [AwayDates], logged: Set<UUID>) -> Bool {
        night.isPlanned && night.date >= today && !logged.contains(night.id) && night.leftoversFrom == nil
            && night.effort != .event && !night.readsAway(in: away, today: today)
    }

    /// Every other night of the week, in date order, each saying whether it can take `source`'s dinner.
    static func options(for source: WeekNight, in nights: [WeekNight], today: CalendarDay, away: [AwayDates],
                        logged: Set<UUID>) -> [Option] {
        let sourceLeftovers = nights.first { $0.leftoversFrom == source.id }
        return nights.filter { $0.id != source.id }.sorted { $0.date < $1.date }.map { night in
            Option(night: night, blocker: blocker(for: night, source: source, sourceLeftovers: sourceLeftovers, nights: nights,
                                                  today: today, away: away, logged: logged))
        }
    }

    private static func blocker(for night: WeekNight, source: WeekNight, sourceLeftovers: WeekNight?, nights: [WeekNight],
                                today: CalendarDay, away: [AwayDates], logged: Set<UUID>) -> Blocker? {
        if night.date < today { return .past }
        if logged.contains(night.id) { return .logged }
        if night.effort == .event { return .event }
        if night.locked { return .locked }
        if night.readsAway(in: away, today: today) { return .away }
        if night.leftoversFrom != nil { return .leftoversNight }
        if night.mealID == source.mealID && night.quickPick == source.quickPick { return .sameDinner }
        if let sourceLeftovers, sourceLeftovers.date <= night.date { return .leftoversFirst(sourceLeftovers.date) }
        if let theirs = nights.first(where: { $0.leftoversFrom == night.id }), theirs.date <= source.date {
            return .theirLeftoversFirst(theirs.date)
        }
        return nil
    }

    /// The flags for `night`'s dish as it would be on `target`, for whoever's home there: the card's own rule, so the sheet
    /// and the card never disagree. A quick pick has no ingredients to flag, and a dish the library can't find says it
    /// couldn't be checked.
    static func allergyCheck(of night: WeekNight, on target: WeekNight, library: [LibraryMeal],
                             allergies: [MemberAllergies], lookup: LibraryLookup) -> AllergyCheck {
        guard let mealID = night.mealID else { return AllergyCheck() }
        return NightBadges.allergyCheck(dish: library.first { $0.id == mealID }, library: library, allergies: allergies,
                                        home: target.allergyHome(allergies), lookup: lookup)
    }

    /// The words under a night that can't be chosen.
    static func reason(_ blocker: Blocker, today: CalendarDay, calendar: Calendar = .current) -> String {
        switch blocker {
        case .past: String(localized: "Already gone by")
        case .logged: String(localized: "Dinner's already logged")
        case .event: String(localized: "An event night")
        case .locked: String(localized: "Locked. Unlock it to move a dish here")
        case .away: String(localized: "The family is away")
        case .leftoversNight: String(localized: "Leftovers follow their dish. Move the dish instead")
        case .leftoversFirst(let date):
            String(localized: "This dish has leftovers \(DayCardText.dayLabel(for: date, today: today, calendar: calendar)), so it has to stay before them",
                   comment: "Move to another night: why a doubled dish can't go on or after its leftovers night")
        case .theirLeftoversFirst(let date):
            String(localized: "The dish there has leftovers \(DayCardText.dayLabel(for: date, today: today, calendar: calendar)), which would come first",
                   comment: "Move to another night: why trading would put another dish's leftovers before it")
        case .sameDinner: String(localized: "Already the same dinner")
        }
    }
}

/// What `move_dish` is told the device saw on both nights, so a stale phone is refused rather than trading something it
/// never saw.
struct MoveDishRequest: Equatable, Sendable, Encodable {
    let fromNightID: UUID
    let toNightID: UUID
    let expectedFromMeal: UUID?
    let expectedFromPick: QuickPick?
    let expectedToMeal: UUID?
    let expectedToPick: QuickPick?

    init(from night: WeekNight, to target: WeekNight) {
        fromNightID = night.id
        toNightID = target.id
        expectedFromMeal = night.mealID
        expectedFromPick = night.quickPick
        expectedToMeal = target.mealID
        expectedToPick = target.quickPick
    }

    enum CodingKeys: String, CodingKey {
        case fromNightID = "from_night"
        case toNightID = "to_night"
        case expectedFromMeal = "expected_from_meal"
        case expectedFromPick = "expected_from_pick"
        case expectedToMeal = "expected_to_meal"
        case expectedToPick = "expected_to_pick"
    }

    /// Every argument sent, nulls included: PostgREST matches functions by argument names.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fromNightID, forKey: .fromNightID)
        try container.encode(toNightID, forKey: .toNightID)
        try container.encode(expectedFromMeal, forKey: .expectedFromMeal)
        try container.encode(expectedFromPick, forKey: .expectedFromPick)
        try container.encode(expectedToMeal, forKey: .expectedToMeal)
        try container.encode(expectedToPick, forKey: .expectedToPick)
    }
}
