import Foundation
import Testing
@testable import Foon

/// Quiet Kitchen group 10: the "Home tonight?" card flags tonight's dish the same way tonight's day card does.
@MainActor
struct CheckInAllergyTests {
    private let today = CalendarDay(year: 2037, month: 11, day: 1)
    private let nora = MemberAllergies(memberID: UUID(), firstName: "Nora", allergens: [.milk])
    private let library = LibraryMeal.sampleLibrary
    private var macAndCheese: LibraryMeal { library[1] }

    private func night(meal: UUID? = nil, pick: QuickPick? = nil, leftoversFrom: UUID? = nil, offset: Int = 0,
                       home: [UUID: Bool] = [:]) -> WeekNight {
        WeekNight(id: UUID(), date: today.adding(days: offset), effort: .normal, dinnerTime: "18:00", mealID: meal,
                  mealName: meal.map { _ in "Dinner" }, quickPick: pick, locked: false, attendance: home,
                  leftoversFrom: leftoversFrom, stashItemID: nil)
    }

    private func texts(_ check: AllergyCheck) -> [String] {
        check.flags.map(\.summary) + (check.note.map { [$0] } ?? [])
    }

    /// What tonight's day card says about allergies, so the two can't disagree.
    private func cardTexts(_ target: WeekNight, nights: [WeekNight], lookup: LibraryLookup = .loaded) -> [String] {
        WeekStore.planCard(for: target, nights: nights, members: [], library: library, allergies: [nora],
                           settings: HouseholdSettings(), today: today, minuteNow: 0, lookup: lookup)
            .badges.compactMap { badge in
                switch badge {
                case .allergy(let text), .allergyUnchecked(let text): text
                default: nil
                }
            }
    }

    private func check(_ target: WeekNight, nights: [WeekNight], lookup: LibraryLookup = .loaded) -> AllergyCheck {
        NightBadges.allergyCheck(for: target, nights: nights, library: library, allergies: [nora], lookup: lookup)
    }

    @Test func flagsTonightsDishForWhoeversHome() {
        let tonight = night(meal: macAndCheese.id)
        #expect(!check(tonight, nights: [tonight]).flags.isEmpty)
        #expect(texts(check(tonight, nights: [tonight])) == cardTexts(tonight, nights: [tonight]))
    }

    @Test func someoneOutTonightIsntFlagged() {
        let tonight = night(meal: macAndCheese.id, home: [nora.memberID: false])
        #expect(check(tonight, nights: [tonight]) == AllergyCheck())
    }

    @Test func leftoversCarryTheDishsFlags() {
        let cooked = night(meal: macAndCheese.id, offset: -1)
        let tonight = night(pick: .leftovers, leftoversFrom: cooked.id)
        let nights = [cooked, tonight]
        #expect(!check(tonight, nights: nights).flags.isEmpty)
        #expect(texts(check(tonight, nights: nights)) == cardTexts(tonight, nights: nights))
    }

    @Test func aDishTheLibraryCantFindSaysItCouldntBeChecked() {
        let tonight = night(meal: UUID())
        #expect(check(tonight, nights: [tonight]).note != nil)
        #expect(texts(check(tonight, nights: [tonight])) == cardTexts(tonight, nights: [tonight]))
    }

    @Test func outOfDateAllergiesAndMissingLeftoversSayTheSameAsTheCard() {
        let tonight = night(meal: macAndCheese.id)
        #expect(texts(check(tonight, nights: [tonight], lookup: .failed))
            == cardTexts(tonight, nights: [tonight], lookup: .failed))
        let cooked = night(meal: UUID(), offset: -1)
        let leftovers = night(pick: .leftovers, leftoversFrom: cooked.id)
        #expect(check(leftovers, nights: [cooked, leftovers]).note != nil)
        #expect(texts(check(leftovers, nights: [cooked, leftovers])) == cardTexts(leftovers, nights: [cooked, leftovers]))
    }

    @Test func takeoutHasNothingToFlag() {
        let tonight = night(pick: .takeout)
        #expect(check(tonight, nights: [tonight]) == AllergyCheck())
        #expect(cardTexts(tonight, nights: [tonight]).isEmpty)
    }
}
