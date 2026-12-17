import Foundation

/// An idea's allergy flags (docs/spec.md → Ideas tab), for everyone, since an idea isn't on a night yet. A dish from the
/// library is checked like any dish. A name or a link has no ingredients: the name is matched as it is ("Crab legs" is
/// shellfish), and a note says the rest can't be checked, because no flag mustn't read as safe.
enum IdeaAllergies {
    static func check(mealID: UUID?, title: String?, library: [LibraryMeal], allergies: [MemberAllergies],
                      lookup: LibraryLookup) -> AllergyCheck {
        if let mealID {
            return NightBadges.allergyCheck(dish: library.first { $0.id == mealID }, library: library, allergies: allergies,
                                            home: Set(allergies.map(\.memberID)), lookup: lookup)
        }
        if lookup == .unread { return .unread }
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let flags = name.isEmpty ? [] : AllergyMatcher.flags(ingredients: [name], members: allergies)
        let note = allergies.contains(where: \.hasAllergies)
            ? String(localized: "No ingredients yet, so allergies can't be checked")
            : lookup.isOutOfDate ? AllergyMatcher.outOfDateNote : nil
        return AllergyCheck(flags: flags, note: note)
    }
}
