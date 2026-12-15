import Foundation
import Testing
@testable import Foon

/// The idea screens (#393): an idea's allergy flags and who said me too.
@MainActor
struct IdeaDetailTests {
    private let nora = MemberAllergies(memberID: UUID(), firstName: "Nora", allergens: [.shellfish, .milk])
    private let ann = MemberAllergies(memberID: UUID(), firstName: "Ann")

    private func texts(mealID: UUID? = nil, title: String?, library: [LibraryMeal] = [], members: [MemberAllergies]? = nil,
                       lookup: LibraryLookup = .loaded) -> [String] {
        IdeaAllergies.check(mealID: mealID, title: title, library: library, allergies: members ?? [nora, ann],
                            lookup: lookup).texts
    }

    @Test func aLibraryDishIsCheckedForEveryone() {
        let alfredo = LibraryMeal.fixture(name: "Alfredo", ingredients: ["pasta", "heavy cream"])
        #expect(texts(mealID: alfredo.id, title: nil, library: [alfredo]) == ["Contains milk (Nora)"])
    }

    @Test func aNamedIdeaMatchesItsNameAndSaysTheRestCantBeChecked() {
        #expect(texts(title: "Crab legs")
            == ["Contains shellfish (Nora)", "No ingredients yet, so allergies can't be checked"])
        #expect(texts(title: "  ") == ["No ingredients yet, so allergies can't be checked"])
    }

    @Test func aFamilyWithNoAllergiesHearsNothing() {
        #expect(texts(title: "Crab legs", members: [ann]).isEmpty)
        #expect(texts(title: "Crab legs", members: [ann], lookup: .failed) == [AllergyMatcher.outOfDateNote])
    }

    @Test func aDishNotInTheLibrarySaysItCantBeChecked() {
        #expect(!texts(mealID: UUID(), title: nil).isEmpty)
    }

    @Test func meToosNameEveryoneInFamilyOrder() {
        let household = UUID()
        let people = ["Nora", "Owen", "Ben"].map { name in
            Member(id: UUID(), householdID: household, firstName: name, avatar: nil, ageGroup: .adult, guardian: false,
                   role: .member, status: .active, awayUntil: nil, userID: nil, attendanceDefaults: nil, separately: false)
        }
        let asked = DinnerRequest(requestedByMemberID: people[2].id, title: "Crab legs",
                                  plusOnes: [people[1].id, people[0].id])
        #expect(RequestText.meToos(asked, members: people) == "Nora and Owen")
        #expect(RequestText.meToos(DinnerRequest(requestedByMemberID: people[2].id), members: people) == nil)
        #expect(RequestText.meTooCount(1) == "1 me-too")
        #expect(RequestText.meTooCount(2) == "2 me-toos")
    }
}
