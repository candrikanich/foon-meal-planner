import Foundation
import Testing
@testable import Foon

/// Allergy flags on dishes not yet in the library (#389): the add forms, the dish editor and Starter dishes.
struct DraftAllergiesTests {
    private let nora = MemberAllergies(memberID: UUID(), firstName: "Nora", allergens: [.milk])
    private let owen = MemberAllergies(memberID: UUID(), firstName: "Owen", allergens: [.treeNuts])
    private let none = MemberAllergies(memberID: UUID(), firstName: "Ann")

    private func texts(_ ingredients: [String], sides: [MealDraft.Side] = [], library: [LibraryMeal] = [],
                       members: [MemberAllergies]? = nil, lookup: LibraryLookup = .loaded) -> [String] {
        DraftAllergies.check(ingredients: ingredients, sides: sides, library: library, members: members ?? [nora, owen],
                             lookup: lookup).texts
    }

    @Test func typedIngredientsFlagEveryone() {
        #expect(texts(["1 cup milk", "almonds", "pasta"]) == ["Contains milk (Nora)", "Contains tree nuts (Owen)"])
    }

    @Test func blankLinesDontCountAsIngredients() {
        #expect(texts(["", "  "]) == ["No ingredients yet, so allergies can't be checked"])
    }

    @Test func nothingToSayWhenNobodyHasAllergies() {
        #expect(texts([], members: [none]).isEmpty)
        #expect(texts(["milk"], members: []).isEmpty)
    }

    @Test func aLibrarySideBringsItsIngredients() {
        let salad = LibraryMeal.fixture(name: "Salad", ingredients: ["parmesan cheese"])
        #expect(texts(["beef"], sides: [.meal(salad.id)], library: [salad]) == ["Contains milk (Nora)"])
    }

    @Test func anItemSideIsItsOwnIngredient() {
        #expect(texts(["beef"], sides: [.item("Almond cake")]) == ["Contains tree nuts (Owen)"])
    }

    @Test func aBareOrMissingSideSaysItCantBeChecked() {
        let bread = LibraryMeal.fixture(name: "Cornbread", ingredients: [])
        #expect(texts(["beef"], sides: [.meal(bread.id)], library: [bread])
            == ["No ingredients for Cornbread yet, so allergies can't be checked"])
        #expect(texts(["beef"], sides: [.meal(UUID())])
            == ["Couldn't find a side for this dish, so allergies can't be checked"])
    }

    @Test func aSideTypedButNotAddedCountsTheWaySaveWillAddIt() {
        let salad = LibraryMeal.fixture(name: "Caesar salad", ingredients: ["parmesan cheese"])
        var pending = MealDraft(LibraryMeal.fixture(name: "Tacos", ingredients: ["beef"]))
        pending.addSide("almond cake", library: [salad])
        pending.addSide("caesar SALAD", library: [salad])
        #expect(DraftAllergies.check(ingredients: pending.lines.map(\.name), sides: pending.sides, library: [salad],
                                     members: [nora, owen], lookup: .loaded).texts
            == ["Contains milk (Nora)", "Contains tree nuts (Owen)"])
    }

    @Test func outOfDateAllergiesSaySo() {
        #expect(texts(["milk"], lookup: .failed) == ["Contains milk (Nora)", AllergyMatcher.outOfDateNote])
    }

    @Test func starterDishesUseTheirOwnIngredients() {
        let mac = CatalogDish.fixture(name: "Mac and cheese", ingredients: ["elbow pasta", "cheddar cheese"])
        let bare = CatalogDish.fixture(name: "Mystery", ingredients: [])
        #expect(DraftAllergies.check(catalog: mac, members: [nora, owen], lookup: .loaded).texts == ["Contains milk (Nora)"])
        #expect(DraftAllergies.check(catalog: bare, members: [nora], lookup: .loaded).texts
            == ["No ingredients yet, so allergies can't be checked"])
        #expect(DraftAllergies.check(catalog: mac, members: [nora], lookup: .retrying).texts
            == ["Contains milk (Nora)", AllergyMatcher.outOfDateNote])
    }
}
