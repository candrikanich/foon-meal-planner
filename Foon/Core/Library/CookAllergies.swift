import Foundation

/// Cook mode's allergy flags (docs/spec.md → Cook mode), shown up front, since that's where the cooking happens.
/// On tonight's dish they cover whoever is home, the same people as tonight's card; any other time, everyone.
/// The check is `NightBadges.allergyCheck`, so a dish it can't check, or allergies that may be out of date, say so.
enum CookAllergies {
    static func check(meal: LibraryMeal, tonight: WeekNight?, library: [LibraryMeal], allergies: [MemberAllergies],
                      lookup: LibraryLookup) -> AllergyCheck {
        let home = tonight.flatMap { $0.mealID == meal.id ? $0.allergyHome(allergies) : nil }
            ?? Set(allergies.map(\.memberID))
        return NightBadges.allergyCheck(dish: meal, library: library, allergies: allergies, home: home, lookup: lookup)
    }
}
