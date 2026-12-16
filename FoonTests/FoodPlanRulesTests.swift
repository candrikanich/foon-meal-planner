import Foundation
import Supabase
import Testing
@testable import Foon

/// Keep weeknights quick and meat-free nights (#410).
struct FoodRuleBookTests {
    private func book(_ json: String) throws -> FoodRuleBook {
        try JSONDecoder().decode(FoodRuleBook.self, from: Data(json.utf8))
    }

    @Test func readsAllThreeKindsOfEntry() throws {
        let book = try book(#"""
        [{"avoid": "meat", "when": "fridays"}, {"avoid": "quick_weeknights", "days": [1, 2, 3, 4]},
         {"avoid": "meat_free_nights", "count": 2}]
        """#)
        #expect(book.rules == [FoodRule(avoid: .meat, nights: .fridays)])
        #expect(book.quickWeekdays == [1, 2, 3, 4])
        #expect(book.meatFreeNights == 2)
    }

    @Test func oneBadEntryCostsNothingElse() throws {
        let book = try book(#"""
        [{"avoid": "dairy", "when": "every_night"}, {"nonsense": true}, {"avoid": "quick_weeknights", "days": "all"},
         {"avoid": "meat_free_nights", "count": 3}, {"avoid": "pork", "when": "every_night"}]
        """#)
        #expect(book.rules == [FoodRule(avoid: .pork, nights: .everyNight)])
        #expect(book.quickWeekdays.isEmpty)
        #expect(book.meatFreeNights == 3)
    }

    @Test func valuesOutOfRangeAreClamped() throws {
        let book = try book(#"[{"avoid": "quick_weeknights", "days": [0, 3, 9]}, {"avoid": "meat_free_nights", "count": 40}]"#)
        #expect(book.quickWeekdays == [3])
        #expect(book.meatFreeNights == 7)
    }

    @Test func settingsReadThemAndASettingsSaveDoesntCarryThem() throws {
        let json = #"{"food_rules": [{"avoid": "quick_weeknights", "days": [5]}, {"avoid": "meat_free_nights", "count": 1}]}"#
        let settings = try JSONDecoder().decode(HouseholdSettings.self, from: Data(json.utf8))
        #expect(settings.quickWeekdays == [5])
        #expect(settings.meatFreeNights == 1)
        #expect(settings.foodRuleCount == 2)
        let saved = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        #expect(!saved.contains("food_rules"), "a stale copy can't undo another planner's rule")
    }

    @Test func theServerIsToldWhatToKeep() {
        #expect(PlanRule.quickWeeknights([4, 1, 2]).serverValues.onNights == "1,2,4")
        #expect(PlanRule.quickWeeknights([]).serverValues.onNights == nil)
        #expect(PlanRule.quickWeeknights([1]).serverValues.avoid == "quick_weeknights")
        #expect(PlanRule.meatFreeNights(3).serverValues.onNights == "3")
        #expect(PlanRule.meatFreeNights(0).serverValues.onNights == nil)
        #expect(PlanRule.meatFreeNights(1).serverValues.avoid == "meat_free_nights")
    }
}

struct MeatFreeMatcherTests {
    private func isMeatFree(_ name: String, _ ingredients: [String], sides: [MealSide] = [], library: [LibraryMeal] = []) -> Bool {
        var meal = LibraryMeal.fixture(name: name, ingredients: ingredients)
        meal.sides = sides
        return FoodRuleMatcher.isMeatFree(meal, library: library + [meal])
    }

    @Test func aDishWithMeatlessIngredientsIs() {
        #expect(isMeatFree("Rice and beans", ["rice", "black beans", "salsa"]))
        #expect(isMeatFree("Cheese pizza", ["dough", "mozzarella", "tomato sauce"]))
    }

    @Test func aDishThatListsNothingCantBeChecked() {
        #expect(!isMeatFree("Rice and beans", []))
    }

    @Test(arguments: [["rice", "ground beef"], ["pasta", "bacon bits"], ["rice", "chicken broth"], ["tortillas", "pulled pork"]])
    func meatInTheIngredientsIsNotMeatFree(ingredients: [String]) {
        #expect(!isMeatFree("Dinner", ingredients))
    }

    @Test(arguments: [["rice", "salmon fillet"], ["pasta", "shrimp"], ["toast", "canned tuna"], ["rice", "anchovies"]])
    func fishAndShellfishAreNotMeatFreeEither(ingredients: [String]) {
        #expect(!isMeatFree("Dinner", ingredients))
    }

    @Test func aNameThatLooksLikeMeatIsNotMeatFreeWhateverItLists() {
        #expect(!isMeatFree("Beef stew", ["carrots", "potatoes"]))
    }

    @Test func aSideCounts() {
        let sausage = LibraryMeal.fixture(name: "Sausage links", ingredients: ["sausage"])
        #expect(!isMeatFree("Pancakes", ["flour", "milk"], sides: [.meal(sausage.id)], library: [sausage]))
        #expect(!isMeatFree("Pancakes", ["flour", "milk"], sides: [.item(itemID: UUID(), name: "bacon")]))
        #expect(isMeatFree("Pancakes", ["flour", "milk"], sides: [.item(itemID: UUID(), name: "fruit salad")]))
    }

    @Test func aSideDishIsReadByNameAndMustListIngredients() {
        let kielbasa = LibraryMeal.fixture(name: "Kielbasa")
        #expect(!isMeatFree("Mac and cheese", ["macaroni", "cheese"], sides: [.meal(kielbasa.id)], library: [kielbasa]),
                "the side's name reads as meat, and it lists nothing")
        let namedOnly = LibraryMeal.fixture(name: "Kielbasa", ingredients: ["paprika"])
        #expect(!isMeatFree("Mac and cheese", ["macaroni", "cheese"], sides: [.meal(namedOnly.id)], library: [namedOnly]))
        let unlisted = LibraryMeal.fixture(name: "Green salad")
        #expect(!isMeatFree("Mac and cheese", ["macaroni", "cheese"], sides: [.meal(unlisted.id)], library: [unlisted]),
                "a side that lists nothing can't be checked")
        let salad = LibraryMeal.fixture(name: "Green salad", ingredients: ["lettuce"])
        #expect(isMeatFree("Mac and cheese", ["macaroni", "cheese"], sides: [.meal(salad.id)], library: [salad]))
        #expect(!isMeatFree("Mac and cheese", ["macaroni", "cheese"], sides: [.meal(UUID())]), "not in the library")
        var retired = kielbasa
        retired.status = .retired
        #expect(isMeatFree("Mac and cheese", ["macaroni", "cheese"], sides: [.meal(retired.id)], library: [retired]),
                "a retired side isn't served")
        #expect(!isMeatFree("Mac and cheese", ["macaroni", "cheese"], sides: [.item(itemID: UUID(), name: "Kielbasa")]))
    }

    @Test func aVeggieBurgerReadsAsMeatFree() {
        #expect(isMeatFree("Veggie burgers", ["black bean patties", "buns", "lettuce"]))
    }
}

/// A June week, Sunday to Saturday: Monday to Thursday are the 14th to the 17th.
struct QuickWeeknightsTests {
    private let sunday = CalendarDay(year: 2027, month: 6, day: 13)
    private let nora = UUID()
    private let seeds = UInt64(0)..<40

    private func settings(quick: Set<Int> = PlanRule.defaultQuickWeekdays) -> HouseholdSettings {
        var settings = HouseholdSettings()
        settings.newDishesPerWeek = 0
        settings.leftoverNights = 0
        settings.quickWeekdays = quick
        return settings
    }

    private var nights: [PlanningNight] {
        (0..<7).map { PlanningNight(id: UUID(), date: sunday.adding(days: $0), attendance: [nora: true]) }
    }

    private func slow(_ name: String) -> LibraryMeal {
        var meal = LibraryMeal.fixture(name: name)
        meal.cookMinutes = 90
        return meal
    }

    private func isWeeknight(_ plan: NightPlan) -> Bool { (1...4).contains(plan.date.isoWeekday) }

    @Test func aDishAnHourOrMoreIsFullEffortUnlessTaggedQuick() {
        var roast = LibraryMeal.fixture(name: "Pot roast")
        #expect(!roast.isFullEffort, "no cook time, so Foon can't tell")
        roast.cookMinutes = 59
        #expect(!roast.isFullEffort)
        roast.cookMinutes = 60
        #expect(roast.isFullEffort)
        roast.tags = [.quick]
        #expect(!roast.isFullEffort)
    }

    @Test func aBuildKeepsFullEffortDishesOffTheQuickNights() {
        let quick = (0..<4).map { LibraryMeal.fixture(name: "Quick dish \($0)", tags: [.quick]) }
        let plain = (0..<3).map { LibraryMeal.fixture(name: "Plain dish \($0)") }
        let long = (0..<3).map { slow("Slow roast \($0)") }
        var onLongerNights = false
        for seed in seeds {
            let plans = BuildMyWeek.draft(PlanningInputs(nights: nights, meals: quick + plain + long, settings: settings()), seed: seed)
            let longIDs = Set(long.map(\.id))
            for plan in plans where isWeeknight(plan) {
                #expect(plan.pick?.mealID.map(longIDs.contains) != true, "a long dish on a quick night, seed \(seed)")
            }
            onLongerNights = onLongerNights || plans.contains { !isWeeknight($0) && $0.pick?.mealID.map(longIDs.contains) == true }
        }
        #expect(onLongerNights, "the weekend still gets them")
    }

    @Test func aLongDishComesOnlyWhenNothingElseFitsAndSaysSo() {
        let only = slow("Slow roast")
        for seed in seeds {
            let plans = BuildMyWeek.draft(PlanningInputs(nights: nights, meals: [only], settings: settings()), seed: seed)
            #expect(plans.filter { $0.pick?.mealID == only.id }.count == 1, "one dish, one night")
        }
        // A night the rule applies to takes it as a last resort rather than saying nothing fits.
        let plans = BuildMyWeek.draft(PlanningInputs(nights: Array(nights.dropFirst(1).prefix(1)), meals: [only],
                                                     settings: settings()), seed: 1)
        #expect(plans.first?.pick == .meal(only.id))
        #expect(plans.first?.reason == .longerThanUsualWeeknight)
    }

    @Test func quickDishesLeanAheadOnQuickNights() {
        let quick = LibraryMeal.fixture(name: "Quick dish", tags: [.quick])
        let others = (0..<5).map { LibraryMeal.fixture(name: "Dish \($0)") }
        var withRule = 0, without = 0
        let monday = Array(nights.dropFirst(1).prefix(1))
        for seed in UInt64(0)..<400 {
            let a = BuildMyWeek.draft(PlanningInputs(nights: monday, meals: [quick] + others, settings: settings()), seed: seed)
            let b = BuildMyWeek.draft(PlanningInputs(nights: monday, meals: [quick] + others, settings: settings(quick: [])), seed: seed)
            withRule += a.first?.pick == .meal(quick.id) ? 1 : 0
            without += b.first?.pick == .meal(quick.id) ? 1 : 0
        }
        #expect(withRule > without + 40, "\(withRule) with the rule, \(without) without")
    }

    @Test func theChipSaysQuickForAWeeknight() {
        let quick = LibraryMeal.fixture(name: "Quick dish", tags: [.quick])
        let plans = BuildMyWeek.draft(PlanningInputs(nights: Array(nights.dropFirst(1).prefix(1)), meals: [quick], settings: settings()),
                                      seed: 3)
        #expect(plans.first?.reason == .quickForWeeknight)
    }

    @Test func aRuleThatIsOffChangesNothing() {
        let meals = (0..<6).map { LibraryMeal.fixture(name: "Dish \($0)") } + [slow("Slow roast")]
        let week = nights
        for seed in seeds {
            let off = BuildMyWeek.draft(PlanningInputs(nights: week, meals: meals, settings: settings(quick: [])), seed: seed)
            let again = BuildMyWeek.draft(PlanningInputs(nights: week, meals: meals, settings: settings(quick: [])), seed: seed)
            #expect(off == again)
            #expect(off.allSatisfy { $0.reason != .quickForWeeknight && $0.reason != .longerThanUsualWeeknight })
        }
    }

    @Test func aSwapSuggestsQuickDishesAndShowsWhy() {
        let quick = (0..<3).map { LibraryMeal.fixture(name: "Quick dish \($0)", tags: [.quick]) }
        let long = slow("Slow roast")
        let week = nights
        let tuesday = week[2]
        let suggestions = BuildMyWeek.suggestions(night: tuesday.id, inputs: PlanningInputs(nights: week, meals: quick + [long],
                                                                                       settings: settings()), seed: 5, count: 4)
        #expect(suggestions.count == 4)
        #expect(suggestions.prefix(3).allSatisfy { $0.reason == .quickForWeeknight })
        #expect(suggestions.last == BuildMyWeek.Suggestion(mealID: long.id, reason: .longerThanUsualWeeknight),
                "the long one comes last, once the quick ones are used")
    }

    @Test func aShuffleKeepsLongDishesOffToo() {
        let quick = LibraryMeal.fixture(name: "Quick dish", tags: [.quick])
        let plain = LibraryMeal.fixture(name: "Plain dish")
        let long = slow("Slow roast")
        var week = nights
        week[2].mealID = quick.id
        for seed in seeds {
            let inputs = PlanningInputs(nights: week, meals: [quick, plain, long], settings: settings())
            #expect(BuildMyWeek.shuffle(night: week[2].id, inputs: inputs, seed: seed)?.pick == .meal(plain.id))
        }
    }

    @Test func requestsAndTraditionsStillLandBecauseTheFamilyChoseThem() {
        let roast = slow("Slow roast")
        let monday = nights[1]
        let inputs = PlanningInputs(nights: [monday], meals: [roast], settings: settings(),
                                    requests: [DatedRequest(mealID: roast.id, date: monday.date, requesterID: nora)])
        #expect(BuildMyWeek.draft(inputs, seed: 1).first?.pick == .meal(roast.id))
    }
}

/// The same June week, for meat-free nights.
struct MeatFreeNightsTests {
    private let sunday = CalendarDay(year: 2027, month: 6, day: 13)
    private let nora = UUID()
    private let seeds = UInt64(0)..<40

    private func settings(_ count: Int) -> HouseholdSettings {
        var settings = HouseholdSettings()
        settings.newDishesPerWeek = 0
        settings.leftoverNights = 0
        settings.meatFreeNights = count
        return settings
    }

    private var nights: [PlanningNight] {
        (0..<7).map { PlanningNight(id: UUID(), date: sunday.adding(days: $0), attendance: [nora: true]) }
    }

    private let meatFree = (0..<4).map { LibraryMeal.fixture(name: "Veggie dish \($0)", ingredients: ["rice", "beans"]) }
    private let meaty = (0..<8).map { LibraryMeal.fixture(name: "Beef dish \($0)", ingredients: ["ground beef"]) }
    private let unknown = (0..<3).map { LibraryMeal.fixture(name: "Family dish \($0)") }

    private func count(_ plans: [NightPlan], in ids: Set<UUID>) -> Int {
        plans.filter { $0.pick?.mealID.map(ids.contains) == true }.count
    }

    @Test func aBuildFillsExactlyThatManyNightsWithMeatFreeDishes() {
        let ids = Set(meatFree.map(\.id))
        for count in 1...3 {
            for seed in seeds {
                let plans = BuildMyWeek.draft(PlanningInputs(nights: nights, meals: meatFree + meaty, settings: settings(count)), seed: seed)
                #expect(self.count(plans, in: ids) >= count, "asked for \(count), seed \(seed)")
                #expect(plans.filter { $0.reason == .meatFreeNight }.count == count)
            }
        }
    }

    @Test func theNightsAreSpreadAcrossTheWeek() {
        for seed in seeds {
            let plans = BuildMyWeek.draft(PlanningInputs(nights: nights, meals: meatFree + meaty, settings: settings(2)), seed: seed)
            let chosen = plans.filter { $0.reason == .meatFreeNight }.map { $0.date.days(since: sunday) }
            #expect(chosen == [1, 5], "two nights go in the middle of each half")
        }
    }

    @Test func aDishFoonCantCheckNeverCounts() {
        let ids = Set(meatFree.map(\.id))
        for seed in seeds {
            let plans = BuildMyWeek.draft(PlanningInputs(nights: nights, meals: unknown + meaty, settings: settings(3)), seed: seed)
            #expect(plans.filter { $0.reason == .meatFreeNight }.isEmpty, "nothing can be called meat-free")
            #expect(count(plans, in: ids) == 0)
        }
    }

    @Test func aWeekWithTooFewMeatFreeDishesGetsFewerNotAWrongOne() {
        let only = meatFree[0]
        for seed in seeds {
            let plans = BuildMyWeek.draft(PlanningInputs(nights: nights, meals: [only] + meaty, settings: settings(4)), seed: seed)
            #expect(plans.filter { $0.reason == .meatFreeNight }.count == 1)
            #expect(plans.filter { $0.pick?.mealID == only.id }.count == 1)
        }
    }

    @Test func aKeptNightAlreadyHoldingOneCountsTowardIt() {
        var week = nights
        week[3].mealID = meatFree[0].id
        week[3].locked = true
        for seed in seeds {
            let plans = BuildMyWeek.draft(PlanningInputs(nights: week, meals: meatFree + meaty, settings: settings(2)), seed: seed)
            #expect(plans.filter { $0.reason == .meatFreeNight }.count == 1, "one more, not two")
            #expect(count(plans, in: Set(meatFree.map(\.id))) >= 2)
        }
    }

    /// Fill remaining nights locks what's there and drafts the rest, so it adds only the meat-free nights still missing.
    @Test func fillAddsWhatsMissingLikeABuild() {
        var week = nights
        week[0].mealID = meaty[0].id
        week[0].locked = true
        week[1].mealID = meatFree[0].id
        week[1].locked = true
        for seed in seeds {
            let plans = BuildMyWeek.draft(PlanningInputs(nights: week, meals: meatFree + meaty, settings: settings(3)), seed: seed)
            #expect(plans.filter { $0.reason == .meatFreeNight }.count == 2, "three asked, one already there")
            #expect(plans[0].pick == .meal(meaty[0].id) && plans[1].pick == .meal(meatFree[0].id))
        }
    }

    @Test func zeroChangesNothing() {
        let meals = meatFree + meaty + unknown
        for seed in seeds {
            let off = BuildMyWeek.draft(PlanningInputs(nights: nights, meals: meals, settings: settings(0)), seed: seed)
            #expect(!off.contains { $0.reason == .meatFreeNight })
        }
    }

    @Test func theSameSeedGivesTheSameWeek() {
        let inputs = PlanningInputs(nights: nights, meals: meatFree + meaty + unknown, settings: settings(3))
        #expect(BuildMyWeek.draft(inputs, seed: 9) == BuildMyWeek.draft(inputs, seed: 9))
    }

    /// A meat-free night never hides an allergy: flags come from the same ingredient lines either way, and the build
    /// doesn't read or filter by allergies at all.
    @Test func itRespectsTheFiltersEveryOtherPickDoes() {
        var snoozed = Set<UUID>()
        snoozed.insert(meatFree[0].id)
        for seed in seeds {
            let plans = BuildMyWeek.draft(PlanningInputs(nights: nights, meals: meatFree + meaty, settings: settings(3),
                                                         snoozedMealIDs: snoozed), seed: seed)
            #expect(!plans.contains { $0.pick?.mealID == meatFree[0].id })
        }
    }

    @Test func aMeatFoodRuleOnTheNightStillWins() {
        var withRule = settings(7)
        withRule.foodRules = [FoodRule(avoid: .meat, nights: .everyNight)]
        for seed in seeds {
            let plans = BuildMyWeek.draft(PlanningInputs(nights: nights, meals: meatFree + meaty, settings: withRule), seed: seed)
            #expect(plans.compactMap(\.pick?.mealID).allSatisfy { id in meatFree.contains { $0.id == id } })
        }
    }
}

@MainActor
struct PlanRuleStoreTests {
    private func household() -> Household {
        Household(id: UUID(), name: "The Smiths", emoji: nil, owner: nil, settings: HouseholdSettings())
    }

    @Test func showsTheListTheServerSendsBack() async {
        let pork = FoodRule(avoid: .pork, nights: .everyNight)
        var client = HouseholdClient.preview(household: household())
        client.setPlanRule = { _, rule in
            #expect(rule == .quickWeeknights([1, 2]))
            return FoodRuleBook(rules: [pork], quickWeekdays: [1, 2], meatFreeNights: 2)
        }
        let store = HouseholdStore(userID: UUID(), client: client)
        await store.load()
        #expect(await store.setPlanRule(.quickWeeknights([1, 2])))
        let settings = store.household?.planningSettings
        #expect(settings?.foodRules == [pork])
        #expect(settings?.quickWeekdays == [1, 2])
        #expect(settings?.meatFreeNights == 2)
    }

    @Test func aRefusalSaysWhoCanAndAFailureSaysCheckYourConnection() async {
        var client = HouseholdClient.preview(household: household())
        client.setPlanRule = { _, _ in throw PostgrestError(code: "42501", message: "only planners") }
        let store = HouseholdStore(userID: UUID(), client: client)
        await store.load()
        #expect(await store.setPlanRule(.meatFreeNights(2)) == false)
        #expect(store.errorMessage == "Only planners can change food rules.")

        client.setPlanRule = { _, _ in throw URLError(.notConnectedToInternet) }
        let offline = HouseholdStore(userID: UUID(), client: client)
        await offline.load()
        #expect(await offline.setPlanRule(.meatFreeNights(2)) == false)
        #expect(offline.errorMessage == "Couldn't save the food rule. Check your connection and try again.")
    }

    @Test func aSettingsSaveFromAnOlderCopyKeepsTheServersRules() async {
        var settings = HouseholdSettings()
        settings.quickWeekdays = [3]
        settings.meatFreeNights = 4
        let store = HouseholdStore(userID: UUID(), client: .preview(household: Household(
            id: UUID(), name: "The Smiths", emoji: nil, owner: nil, settings: settings)))
        await store.load()
        var stale = HouseholdSettings()
        stale.takeoutNights = 2
        await store.updateSettings(stale)
        #expect(store.household?.planningSettings.quickWeekdays == [3])
        #expect(store.household?.planningSettings.meatFreeNights == 4)
        #expect(store.household?.planningSettings.takeoutNights == 2)
    }
}
