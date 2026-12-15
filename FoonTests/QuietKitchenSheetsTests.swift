import Foundation
import Testing
@testable import Foon

/// The lines the Quiet Kitchen sheets add (#387): each is a fact the sheet already had, said where the frames put it.
@MainActor
struct QuietKitchenSheetsTests {
    private let today = CalendarDay(year: 2026, month: 12, day: 15)

    private func night(mealName: String? = nil, quickPick: QuickPick? = nil) -> WeekNight {
        WeekNight(id: UUID(), date: today, effort: .rushed, dinnerTime: nil, mealID: mealName == nil ? nil : UUID(),
                  mealName: mealName, quickPick: quickPick, locked: false, attendance: [:])
    }

    // MARK: - Store mode progress

    @Test func storeModeCountsTheCartAgainstTheWholeTrip() {
        #expect(ListBoard.cartProgress(inCart: 2, toGo: 4) == "2 of 6 in the cart")
        #expect(ListBoard.cartProgress(inCart: 0, toGo: 3) == "0 of 3 in the cart")
        #expect(ListBoard.cartProgress(inCart: 5, toGo: 0) == "5 of 5 in the cart")
    }

    @Test func anEmptyTripHasNoProgressLine() {
        #expect(ListBoard.cartProgress(inCart: 0, toGo: 0) == nil)
    }

    // MARK: - Swap lead-in

    @Test func swapSaysWhatItReplaces() {
        #expect(SwapRow.replacing(night(mealName: "Tacos")) == "Replacing Tacos")
        #expect(SwapRow.replacing(night(quickPick: .takeout)) == "Replacing \(DayCardText.quickPickLabel(.takeout))")
    }

    @Test func anOpenNightHasNothingToReplace() {
        #expect(SwapRow.replacing(night()) == nil)
        #expect(SwapRow.replacing(nil) == nil)
    }

    // MARK: - Plan it hero

    @Test func planItHeroNamesTheCookAndTheTime() {
        #expect(PlanIt.heroDetail(madeBy: "Nora", minutes: (30, false)) == "From Nora · 30 min")
        #expect(PlanIt.heroDetail(madeBy: nil, minutes: (20, true)) == "About 20 min")
        #expect(PlanIt.heroDetail(madeBy: "Nora", minutes: nil) == "From Nora")
        #expect(PlanIt.heroDetail(madeBy: nil, minutes: nil) == nil)
    }

    // MARK: - Vote on dinner count

    @Test func pollSaysHowManyAreChosenAndTheLimits() {
        #expect(PollRules.chosenText(0) == "Pick at least 2 to start.")
        #expect(PollRules.chosenText(1) == "Pick at least 2 to start.")
        #expect(PollRules.chosenText(2) == "2 of 6 chosen.")
        #expect(PollRules.chosenText(6) == "6 of 6 chosen. That's the most a vote can have.")
    }
}
