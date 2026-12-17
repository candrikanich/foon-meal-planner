import Foundation

/// Allergy flags for a dish before it's in the library (docs/spec.md → Adding a meal). Quick add, From a link and the dish
/// editor show them as ingredients are typed, and Starter dishes shows them on every dish, so nobody has to add a dish to
/// find out what's in it. Everyone in the family counts, as on any dish that isn't tonight's, and the matcher is the saved
/// dish's, so the form and the dish agree.
enum DraftAllergies {
    /// What's typed so far, plus the sides: a library side brings its ingredients, an item side is its own name.
    static func check(ingredients: [String], sides: [MealDraft.Side] = [], library: [LibraryMeal],
                      members: [MemberAllergies], lookup: LibraryLookup) -> AllergyCheck {
        if lookup == .unread { return .unread }
        let named = ingredients.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sideMeals = sides.compactMap { side -> LibraryMeal? in
            guard case .meal(let id) = side, let dish = byID[id], dish.status != .retired else { return nil }
            return dish
        }
        let sideItems = sides.compactMap { side -> String? in
            guard case .item(let name) = side else { return nil }
            return name
        }
        let flags = AllergyMatcher.flags(ingredients: named + sideMeals.flatMap { $0.ingredients.map(\.name) } + sideItems,
                                         members: members)
        let hasUnknownSide = sides.contains { side in
            guard case .meal(let id) = side else { return false }
            return byID[id] == nil
        }
        let note = uncheckedNote(isBare: named.isEmpty, bareSides: sideMeals.filter(\.ingredients.isEmpty).map(\.name),
                                 hasUnknownSide: hasUnknownSide, members: members)
        return AllergyCheck(flags: flags, note: note ?? outOfDate(lookup))
    }

    /// A starter dish: its own ingredients are all there is.
    static func check(catalog dish: CatalogDish, members: [MemberAllergies], lookup: LibraryLookup) -> AllergyCheck {
        if lookup == .unread { return .unread }
        let check = AllergyMatcher.check(catalog: dish, members: members)
        return AllergyCheck(flags: check.flags, note: check.note ?? outOfDate(lookup))
    }

    /// The saved dish's wording (`AllergyMatcher.uncheckedNote`): no flag mustn't read as safe, but a family with no
    /// allergies recorded never hears it.
    private static func uncheckedNote(isBare: Bool, bareSides: [String], hasUnknownSide: Bool,
                                      members: [MemberAllergies]) -> String? {
        guard members.contains(where: \.hasAllergies) else { return nil }
        if isBare { return String(localized: "No ingredients yet, so allergies can't be checked") }
        if !bareSides.isEmpty {
            let names = bareSides.formatted(.list(type: .and))
            return String(localized: "No ingredients for \(names) yet, so allergies can't be checked",
                          comment: "A note on a dish: side dishes with no ingredients")
        }
        return hasUnknownSide
            ? String(localized: "Couldn't find a side for this dish, so allergies can't be checked") : nil
    }

    private static func outOfDate(_ lookup: LibraryLookup) -> String? {
        lookup.isOutOfDate ? AllergyMatcher.outOfDateNote : nil
    }
}
