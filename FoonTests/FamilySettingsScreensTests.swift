import Foundation
import Testing
@testable import Foon

/// Quiet Kitchen group 09: what the Family settings screens build from data they already hold.
struct FamilySettingsScreensTests {
    private let nora = MemberAllergies(memberID: UUID(), firstName: "Nora", allergens: [.eggs, .milk])
    private let owen = MemberAllergies(memberID: UUID(), firstName: "Owen", customTexts: ["Kiwi"])
    private let ben = MemberAllergies(memberID: UUID(), firstName: "Ben")

    @Test func allergyLinesNameEachPersonWithAllergies() {
        #expect(FamilySettingsText.allergyLines([nora, ben, owen]) == ["Nora: Milk and Eggs", "Owen: Kiwi"])
    }

    @Test func nobodyWithAllergiesIsSaidOnlyOnceTheyveBeenRead() {
        #expect(FamilySettingsText.allergyNote([ben], lookup: .loaded) == "Nobody in the family has allergies on file.")
        #expect(FamilySettingsText.allergyNote([], lookup: .loading) == "Checking allergies…")
        #expect(FamilySettingsText.allergyNote([nora], lookup: .loaded) == nil)
    }

    @Test func allergiesThatMayBeOutOfDateSaySo() {
        #expect(FamilySettingsText.allergyNote([], lookup: .failed) == AllergyMatcher.outOfDateNote)
        #expect(FamilySettingsText.allergyNote([nora], lookup: .retrying) == AllergyMatcher.outOfDateNote)
    }

    @Test func memoriesGroupByMonthWithTheYearOnlyWhenItIsntThisOne() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func dinner(_ year: Int, _ month: Int, _ day: Int) -> MemoryDinner {
            MemoryDinner(night: MemoryNight(id: UUID(), date: CalendarDay(year: year, month: month, day: day),
                                            dinnerTime: nil, title: "Tacos"), photoIDs: ["a"])
        }
        let dinners = [dinner(2026, 12, 16), dinner(2026, 12, 12), dinner(2026, 11, 24), dinner(2025, 12, 20)]
        let months = DinnerMemories.months(dinners, today: CalendarDay(year: 2026, month: 12, day: 18),
                                           calendar: calendar, locale: Locale(identifier: "en_US"))
        #expect(months.map(\.title) == ["December", "November", "December 2025"])
        #expect(months.map(\.dinners.count) == [2, 1, 1])
    }
}
