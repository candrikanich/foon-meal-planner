import Foundation
import Synchronization
import Testing
@testable import Foon

/// Opening Foon with no signal (#428): the phone keeps no allergies, so every place that would show flags says it can't check.
/// One state (`LibraryLookup.unread`) decides it, so no screen can show nothing, or "no allergies", while the others warn.
struct OfflineLaunchAllergyTests {
    private static let offline = "Can't check allergies offline. Reconnect before cooking."
    private let nora = MemberAllergies(memberID: UUID(), firstName: "Nora", allergens: [.milk])
    private let mac = LibraryMeal.fixture(name: "Mac", ingredients: ["milk"])

    private func night(_ meal: LibraryMeal?) -> WeekNight {
        WeekNight(id: UUID(), date: CalendarDay(year: 2037, month: 11, day: 1), effort: .normal, dinnerTime: "18:00",
                  mealID: meal?.id, mealName: meal?.name ?? "Mac", quickPick: nil, locked: false, attendance: [:])
    }

    private func idea(_ allergies: AllergyCheck = AllergyCheck()) -> TonightRescue.Idea {
        let id = UUID()
        return TonightRescue.Idea(kind: .quickDish(mealID: id), title: "Eggs", why: "Quick", minutes: 20, isEstimate: false,
                                  allergies: allergies, swapChoice: .meal(id: id, name: "Eggs"))
    }

    /// With nothing read, every surface asks the same question of the same state. None lists a flag (there are no allergies
    /// to flag against), and none stays silent.
    @Test func everySurfaceSaysItCantCheckWhenNothingWasRead() {
        let tonight = night(mac)
        let catalog = CatalogDish.fixture(name: "Tacos", ingredients: ["beef"])
        let nothing: [MemberAllergies] = []
        let offer = FreezerStash.Offer(item: FreezerItem(id: UUID(), mealID: mac.id, mealName: mac.name, madeOn: CalendarDay(year: 2037, month: 10, day: 20), state: .in), meal: mac, flags: [])
        let checks: [String: AllergyCheck] = [
            "day card, a dish the library can't find": NightBadges.allergyCheck(dish: nil, library: [], allergies: nothing,
                                                                             home: [], lookup: .unread),
            "day card, a dish": NightBadges.allergyCheck(dish: mac, library: [mac], allergies: nothing, home: [], lookup: .unread),
            "check-in card": NightBadges.allergyCheck(for: tonight, nights: [tonight], library: [], allergies: nothing,
                                                      lookup: .unread),
            "starter dish in Swap": NightBadges.allergyCheck(catalog: catalog, allergies: nothing, home: [], lookup: .unread),
            "cook mode": CookAllergies.check(meal: mac, tonight: tonight, library: [mac], allergies: nothing, lookup: .unread),
            "move": MoveDish.allergyCheck(of: tonight, on: night(nil), library: [], allergies: nothing, lookup: .unread),
            "swap row": SwapRow.allergyCheck(mac, on: tonight, library: [mac], allergies: nothing, lookup: .unread),
            "swap, starter dish": SwapRow.allergyCheck(catalog: catalog, on: tonight, allergies: nothing, lookup: .unread),
            "swap, freezer": SwapRow.allergyCheck(offer: offer, lookup: .unread),
            "plan it": PlanIt.allergyCheck(for: mac, on: tonight, library: [mac], allergies: nothing, lookup: .unread),
            "rescue": RescueRow.allergyCheck(idea(), lookup: .unread),
            "idea, a library dish": IdeaAllergies.check(mealID: mac.id, title: nil, library: [mac], allergies: nothing,
                                                        lookup: .unread),
            "idea, a name": IdeaAllergies.check(mealID: nil, title: "Crab legs", library: [], allergies: nothing, lookup: .unread),
            "draft": DraftAllergies.check(ingredients: ["milk"], library: [], members: nothing, lookup: .unread),
            "draft, starter dish": DraftAllergies.check(catalog: catalog, members: nothing, lookup: .unread)
        ]
        for (surface, check) in checks {
            #expect(check == AllergyCheck(note: Self.offline), "\(surface) says \(check.texts)")
        }
        #expect(AllergyMatcher.offlineNote == Self.offline)
    }

    @Test func aDayCardBadgeSaysIt() {
        let badges = NightBadges.badges(meal: mac, library: [mac], allergies: [], home: [], lookup: .unread)
        #expect(badges == [.allergyUnchecked(Self.offline)])
    }

    /// Never "no allergies": a family with nobody's allergies on file hears the same, since nothing was read.
    @Test func noFlagsAreNeverShownAsSafeWhenNothingWasRead() {
        let withAllergies = NightBadges.allergyCheck(dish: mac, library: [mac], allergies: [nora], home: [nora.memberID],
                                                     lookup: .unread)
        #expect(withAllergies == AllergyCheck(note: Self.offline), "even a stale read doesn't stand in for the real one")
    }

    @Test func foodRulesAndTheFreezerSayItToo() {
        #expect(FamilySettingsText.allergyNote([], lookup: .unread) == Self.offline)
        #expect(FreezerStash.allergyUnknownNote(for: nil, lookup: .unread) == Self.offline)
        #expect(FreezerStash.allergyUnknownNote(for: mac, lookup: .unread) == Self.offline)
    }

    @Test func theOtherStatesAreAsTheyWere() {
        #expect(FreezerStash.allergyUnknownNote(for: nil, lookup: .failed) != nil)
        #expect(FreezerStash.allergyUnknownNote(for: nil, lookup: .loading) == nil)
        #expect(FreezerStash.allergyUnknownNote(for: mac, lookup: .loaded) == nil)
        #expect(FamilySettingsText.allergyNote([], lookup: .loaded) == "Nobody in the family has allergies on file.")
        #expect(NightBadges.allergyCheck(dish: mac, library: [mac], allergies: [nora], home: [nora.memberID], lookup: .loaded)
            .texts == ["Contains milk (Nora)"])
    }

    @Test func unreadMeansOutOfDateAndNotWaiting() {
        #expect(LibraryLookup.unread.isOutOfDate)
        #expect(!LibraryLookup.unread.isWaiting)
    }
}

@MainActor
struct OfflineLaunchLibraryTests {
    private let household = UUID()

    @Test func openedFromTheCopyAllergiesAreUnreadFromTheStartAndRealFlagsReturnOnReconnect() async {
        let online = Mutex(false)
        let nora = Member.fixture(firstName: "Nora")
        let client = LibraryClient.fake(meals: { _ in
            guard online.withLock({ $0 }) else { throw URLError(.notConnectedToInternet) }
            return []
        }, allergies: { _ in
            guard online.withLock({ $0 }) else { throw URLError(.notConnectedToInternet) }
            return [AllergyRow(memberID: nora.id, allergen: .milk, customText: nil)]
        })
        let store = LibraryStore(householdID: household, client: client)
        store.openedFromCopy = true
        #expect(store.lookup == .unread, "before any load: never blank, never waiting")
        await store.load(members: [nora])
        #expect(store.lookup == .unread)
        #expect(store.allergies.isEmpty)

        online.withLock { $0 = true }
        await store.load(members: [nora])
        #expect(store.lookup == .loaded)
        #expect(store.allergies.first?.allergens == [.milk])
    }

    @Test func aLibraryNotOpenedFromTheCopyKeepsItsOwnFailureWording() async {
        let client = LibraryClient.fake(meals: { _ in throw URLError(.notConnectedToInternet) })
        let store = LibraryStore(householdID: household, client: client)
        #expect(store.lookup == .loading)
        await store.load(members: [])
        #expect(store.lookup == .failed)
    }

    @Test func aRefreshThatFailsAfterARealReadStaysOutOfDateRatherThanUnread() async {
        let online = Mutex(true)
        let client = LibraryClient.fake(meals: { _ in
            guard online.withLock({ $0 }) else { throw URLError(.notConnectedToInternet) }
            return []
        })
        let store = LibraryStore(householdID: household, client: client)
        await store.load(members: [])
        online.withLock { $0 = false }
        store.openedFromCopy = true
        await store.load(members: [])
        #expect(store.lookup == .failed, "its last flags still stand, with a note that they may be out of date")
    }
}
