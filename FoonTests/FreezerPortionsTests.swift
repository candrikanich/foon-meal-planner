import Foundation
import Supabase
import Synchronization
import Testing
@testable import Foon

private let today = CalendarDay(year: 2037, month: 11, day: 1)

struct FreezerPortionsTextTests {
    @Test func rowsSayHowManyAreLeft() {
        #expect(FreezerStash.portionsText(4) == "4 portions")
        #expect(FreezerStash.portionsText(1) == "1 portion")
        #expect(FreezerStash.portionsText(nil) == "Some portions", "blank means some")
    }

    @Test func theFieldReadsBlankACountOrSomethingWrong() {
        #expect(FreezerStash.PortionsEntry("") == .some)
        #expect(FreezerStash.PortionsEntry("  ") == .some)
        #expect(FreezerStash.PortionsEntry("4") == .count(4))
        #expect(FreezerStash.PortionsEntry(" 12 ") == .count(12))
        #expect(FreezerStash.PortionsEntry("99") == .count(99))
        #expect(FreezerStash.PortionsEntry("0") == .invalid)
        #expect(FreezerStash.PortionsEntry("100") == .invalid)
        #expect(FreezerStash.PortionsEntry("-2") == .invalid)
        #expect(FreezerStash.PortionsEntry("two") == .invalid)
        #expect(FreezerStash.PortionsEntry("2.5") == .invalid)
    }

    @Test func onlyACountOrBlankCanBeSaved() {
        #expect(FreezerStash.PortionsEntry("").portions == nil)
        #expect(FreezerStash.PortionsEntry("3").portions == 3)
        #expect(FreezerStash.PortionsEntry("x").portions == nil)
        #expect(FreezerStash.PortionsEntry("x").isInvalid)
        #expect(!FreezerStash.PortionsEntry("").isInvalid)
    }
}

struct FreezerPortionsDecodingTests {
    private func decode(_ extra: String) throws -> FreezerItem {
        let json = """
        {"id": "\(UUID().uuidString)", "meal_id": "\(UUID().uuidString)", "made_on": "2037-10-01", "state": "in",
         "meals": {"name": "Chili"}\(extra)}
        """
        return try JSONDecoder().decode(FreezerItem.self, from: Data(json.utf8))
    }

    @Test func aCountReads() throws {
        #expect(try decode(", \"portions\": 4").portions == 4)
    }

    @Test func noCountIsSome() throws {
        #expect(try decode("").portions == nil)
        #expect(try decode(", \"portions\": null").portions == nil)
    }
}

@MainActor
struct FreezerPortionsStoreTests {
    private let chili = LibraryMeal.fixture(name: "Chili")

    private func item(portions: Int? = 4) -> FreezerItem {
        FreezerItem(id: UUID(), mealID: chili.id, mealName: chili.name, madeOn: today.adding(days: -9), state: .in,
                    portions: portions)
    }

    @Test func addingSendsThePortions() async {
        let sent = Mutex<Int?>(nil)
        let called = Mutex(false)
        let store = FreezerStore(householdID: Household.sample.id, client: .fake(
            add: { _, _, _, portions in sent.withLock { $0 = portions }; called.withLock { $0 = true } }
        ))
        #expect(await store.add(mealID: chili.id, madeOn: today, portions: 6))
        #expect(sent.withLock { $0 } == 6)
        #expect(await store.add(mealID: chili.id, madeOn: today))
        #expect(sent.withLock { $0 } == nil, "left blank is some")
        #expect(called.withLock { $0 })
    }

    @Test func useOneAsksTheServerAndReadsTheFreezerBack() async {
        let before = item(portions: 4)
        let after = FreezerItem(id: before.id, mealID: before.mealID, mealName: before.mealName, madeOn: before.madeOn,
                                state: .in, portions: 3)
        let used = Mutex<UUID?>(nil)
        let store = FreezerStore(householdID: Household.sample.id, client: .fake(
            items: { _ in used.withLock { $0 } == nil ? [before] : [after] },
            usePortion: { id in used.withLock { $0 = id } }
        ))
        await store.load()
        await store.usePortion(of: before)
        #expect(used.withLock { $0 } == before.id)
        #expect(store.items.first?.portions == 3)
        #expect(store.errorMessage == nil)
    }

    @Test func useOneForTheLastOneLeavesTheFreezer() async {
        let last = item(portions: 1)
        let gone = FreezerItem(id: last.id, mealID: last.mealID, mealName: last.mealName, madeOn: last.madeOn, state: .used,
                               portions: 1)
        let used = Mutex(false)
        let store = FreezerStore(householdID: Household.sample.id, client: .fake(
            items: { _ in used.withLock { $0 } ? [gone] : [last] }, usePortion: { _ in used.withLock { $0 = true } }
        ))
        await store.load()
        await store.usePortion(of: last)
        #expect(store.inTheFreezer.isEmpty)
        #expect(store.gone(today: today).map(\.id) == [last.id], "used up, so Put back is there")
    }

    @Test func someoneElseUsingItFirstSaysSoAndShowsTheLatest() async {
        let stale = item(portions: 1)
        let store = FreezerStore(householdID: Household.sample.id, client: .fake(
            items: { _ in [] }, usePortion: { _ in throw PostgrestError(code: "FD002", message: "gone") }
        ))
        await store.usePortion(of: stale)
        #expect(store.errorMessage?.contains("already") == true)
        #expect(store.errorMessage?.contains("connection") == false)
    }
}
