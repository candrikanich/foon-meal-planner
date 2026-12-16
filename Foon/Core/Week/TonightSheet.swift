import Foundation

/// The night sheet's rules (docs/spec.md → Cook mode → Tonight sheet). Swap sits beside More, Start cooking
/// is for tonight's dish, and More holds what's used now and then. Every action the sheet had before stays reachable.
enum TonightSheet {
    /// Under More, in this order.
    enum MoreAction: Hashable, Sendable { case rescue, poll, move, doubleIt, undoDouble }

    struct Actions: Equatable, Sendable {
        var swap = false
        var startCooking = false
        var more: [MoreAction] = []
    }

    /// `offersRescue` and `offersPoll` keep their own rules (`TonightRescue.offers`, `PollRules`). `isDoubled`
    /// means the night is either half of a Double it, so Undo replaces Double it. `canMove` is `MoveDish.canMove`:
    /// Move to another night is for planners, on a dinner that's still to come.
    static func actions(canPlan: Bool, isTonight: Bool, dishHasSteps: Bool, offersRescue: Bool, offersPoll: Bool,
                        canDouble: Bool, isDoubled: Bool, canMove: Bool = false) -> Actions {
        let double: [MoreAction] = !canPlan ? [] : isDoubled ? [.undoDouble] : canDouble ? [.doubleIt] : []
        return Actions(swap: canPlan,
                       startCooking: isTonight && dishHasSteps,
                       more: (offersRescue ? [.rescue] : []) + (offersPoll ? [.poll] : [])
                           + (canPlan && canMove ? [.move] : []) + double)
    }

    /// Whether the night's dish has a recipe to cook along with: in the library, with steps, and not from the freezer
    /// stash, which is already cooked (the card offers no recipe there either).
    static func hasRecipe(_ night: WeekNight, meal: LibraryMeal?) -> Bool {
        guard night.stashItemID == nil, let meal, meal.id == night.mealID else { return false }
        return !meal.steps.isEmpty
    }

    /// The allergy lines the night's card shows. The sheet shows the same ones, so the two never disagree.
    static func warnings(_ badges: [DayCardModel.Badge]) -> [String] {
        DayCardText.groupBadges(badges).warnings
    }
}
