import Foundation
import Testing
@testable import Foon

/// Cook mode's allergy flags (#382): the same check the day card makes, for whoever's home when it's tonight's dish.
struct CookModeAllergyTests {
    private let nora = MemberAllergies(memberID: UUID(), firstName: "Nora", allergens: [.milk])
    private let owen = MemberAllergies(memberID: UUID(), firstName: "Owen", allergens: [.treeNuts])
    private let mac = LibraryMeal.fixture(name: "Mac", ingredients: ["milk", "almonds"])

    private func tonight(_ meal: LibraryMeal, home: [UUID: Bool]) -> WeekNight {
        WeekNight(id: UUID(), date: CalendarDay(year: 2037, month: 11, day: 1), effort: .normal, dinnerTime: "18:00",
                  mealID: meal.id, mealName: meal.name, quickPick: nil, locked: false, attendance: home)
    }

    private func texts(_ meal: LibraryMeal, tonight: WeekNight?, lookup: LibraryLookup = .loaded) -> [String] {
        CookAllergies.check(meal: meal, tonight: tonight, library: [meal], allergies: [nora, owen], lookup: lookup)
            .texts
    }

    @Test func tonightsDishFlagsOnlyWhoIsHome() {
        let night = tonight(mac, home: [nora.memberID: true, owen.memberID: false])
        #expect(texts(mac, tonight: night) == ["Contains milk (Nora)"])
    }

    @Test func someoneWithNoAttendanceRowStillCounts() {
        let night = tonight(mac, home: [nora.memberID: true])
        #expect(texts(mac, tonight: night) == ["Contains milk (Nora)", "Contains tree nuts (Owen)"])
    }

    @Test func anotherNightsDishFlagsEveryone() {
        let other = LibraryMeal.fixture(name: "Tacos", ingredients: ["beef"])
        let night = tonight(other, home: [nora.memberID: false, owen.memberID: false])
        #expect(texts(mac, tonight: night) == ["Contains milk (Nora)", "Contains tree nuts (Owen)"])
        #expect(texts(mac, tonight: nil) == ["Contains milk (Nora)", "Contains tree nuts (Owen)"])
    }

    @Test func aDishWithNoIngredientsSaysItCantBeChecked() {
        let bare = LibraryMeal.fixture(name: "Mystery stew", ingredients: [])
        #expect(texts(bare, tonight: nil) == ["No ingredients yet, so allergies can't be checked"])
    }

    @Test func outOfDateAllergiesSaySo() {
        #expect(texts(mac, tonight: nil, lookup: .failed)
            == ["Contains milk (Nora)", "Contains tree nuts (Owen)", AllergyMatcher.outOfDateNote])
    }

    @Test func nobodyWithAllergiesMeansNothingToSay() {
        let check = CookAllergies.check(meal: mac, tonight: nil, library: [mac], allergies: [], lookup: .loaded)
        #expect(check == AllergyCheck())
    }
}
