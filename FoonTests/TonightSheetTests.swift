import Foundation
import Testing
@testable import Foon

/// Which actions the night sheet shows, and where (#385). Every control the sheet had before stays reachable.
struct TonightSheetTests {
    private func actions(canPlan: Bool = true, isTonight: Bool = true, dishHasSteps: Bool = true,
                         offersRescue: Bool = false, offersPoll: Bool = false, canDouble: Bool = false,
                         isDoubled: Bool = false) -> TonightSheet.Actions {
        TonightSheet.actions(canPlan: canPlan, isTonight: isTonight, dishHasSteps: dishHasSteps,
                             offersRescue: offersRescue, offersPoll: offersPoll, canDouble: canDouble,
                             isDoubled: isDoubled)
    }

    @Test func plannersSwapMembersDont() {
        #expect(actions(canPlan: true).swap)
        #expect(!actions(canPlan: false).swap)
    }

    @Test func startCookingOnlyForTonightsDishWithSteps() {
        #expect(actions(isTonight: true, dishHasSteps: true).startCooking)
        #expect(!actions(isTonight: false, dishHasSteps: true).startCooking)
        #expect(!actions(isTonight: true, dishHasSteps: false).startCooking)
    }

    @Test func aFreezerNightHasNothingToCook() {
        let tacos = LibraryMeal.fixture(name: "Tacos", steps: ["Brown the beef."])
        let night = WeekNight(id: UUID(), date: CalendarDay(year: 2037, month: 11, day: 1), effort: .normal,
                              dinnerTime: nil, mealID: tacos.id, mealName: tacos.name, quickPick: nil, locked: false,
                              attendance: [:],
                              stashItemID: UUID())
        #expect(!actions(dishHasSteps: TonightSheet.hasRecipe(night, meal: tacos)).startCooking)
        #expect(TonightSheet.hasRecipe(WeekNight(id: UUID(), date: night.date, effort: .normal, dinnerTime: nil,
                                                 mealID: tacos.id, mealName: tacos.name, quickPick: nil, locked: false,
                                                 attendance: [:]), meal: tacos))
    }

    @Test func membersCanStartCookingToo() {
        #expect(actions(canPlan: false).startCooking, "whoever's cooking may not be a planner")
    }

    @Test func moreHoldsRescueAndPollForAnyone() {
        #expect(actions(canPlan: false, offersRescue: true, offersPoll: true).more == [.rescue, .poll])
    }

    @Test func doubleItIsForPlanners() {
        #expect(actions(canDouble: true).more == [.doubleIt])
        #expect(actions(canPlan: false, canDouble: true).more.isEmpty)
    }

    @Test func aDoubledNightOffersUndoInstead() {
        #expect(actions(canDouble: true, isDoubled: true).more == [.undoDouble])
        #expect(actions(canPlan: false, isDoubled: true).more.isEmpty)
    }

    @Test func moreIsInAFixedOrder() {
        #expect(actions(offersRescue: true, offersPoll: true, canDouble: true).more == [.rescue, .poll, .doubleIt])
    }

    @Test func nothingToOfferMeansNoMore() {
        #expect(actions().more.isEmpty)
    }

    @Test func warningsAreTheCardsAllergyBadgesOnly() {
        let badges: [DayCardModel.Badge] = [.tradition("Taco Tuesday"), .allergy("Contains milk (Nora)"),
                                            .allergyUnchecked("No ingredients yet, so allergies can't be checked")]
        #expect(TonightSheet.warnings(badges)
            == ["Contains milk (Nora)", "No ingredients yet, so allergies can't be checked"])
    }
}
