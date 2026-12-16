import Foundation
import Supabase
import Synchronization
import Testing
@testable import Foon

private let sunday = CalendarDay(year: 2037, month: 11, day: 1)
private let nora = UUID(), owen = UUID()
private let chili = LibraryMeal.fixture(name: "Chili")
private let tacos = LibraryMeal.fixture(name: "Tacos")

private func night(_ offset: Int, meal: LibraryMeal? = nil, pick: QuickPick? = nil, locked: Bool = false,
                   leftoversFrom: UUID? = nil, effort: NightEffort = .normal,
                   home: [UUID: Bool] = [nora: true, owen: true]) -> WeekNight {
    WeekNight(id: UUID(), date: sunday.adding(days: offset), effort: effort, dinnerTime: "18:00", mealID: meal?.id,
              mealName: meal?.name, quickPick: pick, locked: locked, attendance: home, leftoversFrom: leftoversFrom)
}

private func options(_ source: WeekNight, _ nights: [WeekNight], today: CalendarDay = sunday, away: [AwayDates] = [],
                     logged: Set<UUID> = []) -> [MoveDish.Option] {
    MoveDish.options(for: source, in: nights, today: today, away: away, logged: logged)
}

struct MoveDishRulesTests {
    @Test func anEmptyNightIsOfferedAndTakesTheDishWithoutATrade() {
        let monday = night(1, meal: chili), tuesday = night(2)
        let offered = options(monday, [monday, tuesday])
        #expect(offered.map(\.id) == [tuesday.id])
        #expect(offered[0].blocker == nil)
        #expect(!offered[0].isTrade)
    }

    @Test func aNightWithADinnerTradesPlaces() {
        let monday = night(1, meal: chili), tuesday = night(2, meal: tacos)
        #expect(options(monday, [monday, tuesday])[0].isTrade)
        #expect(options(monday, [monday, night(2, pick: .takeout)])[0].isTrade)
    }

    @Test func theNightsComeInDateOrderWithoutTheOneBeingMoved() {
        let monday = night(1, meal: chili), thursday = night(4), tuesday = night(2)
        #expect(options(monday, [thursday, monday, tuesday]).map(\.id) == [tuesday.id, thursday.id])
    }

    @Test func aNightGoneByCantBeChosenAndSaysSo() {
        let monday = night(1, meal: chili), saturdayBefore = night(-1)
        #expect(options(monday, [monday, saturdayBefore], today: sunday)[0].blocker == .past)
        #expect(MoveDish.reason(.past, today: sunday) == "Already gone by")
    }

    @Test func aLoggedNightCantBeChosen() {
        let monday = night(1, meal: chili), tuesday = night(2, meal: tacos)
        #expect(options(monday, [monday, tuesday], logged: [tuesday.id])[0].blocker == .logged)
    }

    @Test func aLockedNightCantBeChosenEvenWhenEmpty() {
        let monday = night(1, meal: chili), tuesday = night(2, locked: true)
        #expect(options(monday, [monday, tuesday])[0].blocker == .locked)
    }

    @Test func anEventNightCantBeChosen() {
        let monday = night(1, meal: chili), friday = night(5, effort: .event)
        #expect(options(monday, [monday, friday])[0].blocker == .event)
    }

    @Test func anAwayNightCantBeChosenButTonightsKeptDinnerIsNotAway() {
        let monday = night(1, meal: chili), tuesday = night(2)
        let away = [AwayDates(from: tuesday.date, to: tuesday.date)]
        #expect(options(monday, [monday, tuesday], away: away)[0].blocker == .away)
        let tonight = night(0, meal: tacos)
        let tonightAway = [AwayDates(from: tonight.date, to: tonight.date)]
        #expect(options(monday, [monday, tonight], today: sunday, away: tonightAway)[0].blocker == nil,
                "what's planned tonight stays, as the server's away rule has it")
    }

    @Test func aLeftoversNightFollowsItsDish() {
        let monday = night(1, meal: chili), tuesday = night(2, pick: .leftovers, leftoversFrom: monday.id)
        let wednesday = night(3)
        #expect(options(wednesday, [monday, tuesday, wednesday]).isEmpty == false)
        #expect(options(monday, [monday, tuesday, wednesday]).first { $0.id == tuesday.id }?.blocker == .leftoversNight)
        #expect(!MoveDish.canMove(tuesday, today: sunday, away: [], logged: []), "the dish moves, not its leftovers")
    }

    @Test func aDoubledDishCantGoOnOrPastItsLeftovers() {
        let monday = night(1, meal: chili), tuesday = night(2, pick: .leftovers, leftoversFrom: monday.id)
        let wednesday = night(3), sunday0 = night(0)
        let all = [sunday0, monday, tuesday, wednesday]
        #expect(options(monday, all).first { $0.id == wednesday.id }?.blocker == .leftoversFirst(tuesday.date))
        #expect(options(monday, all).first { $0.id == sunday0.id }?.blocker == nil, "earlier is fine")
        #expect(MoveDish.reason(.leftoversFirst(tuesday.date), today: sunday).contains("leftovers"))
    }

    @Test func tradingCantPutAnotherDishsLeftoversBeforeIt() {
        let monday = night(1, meal: tacos), tuesday = night(2, meal: chili)
        let wednesday = night(3, pick: .leftovers, leftoversFrom: tuesday.id)
        let all = [monday, tuesday, wednesday]
        #expect(options(monday, all).first { $0.id == tuesday.id }?.blocker == nil, "Monday is before Wednesday")
        let thursday = night(4, meal: tacos)
        let late = [monday, tuesday, wednesday, thursday]
        #expect(options(thursday, late).first { $0.id == tuesday.id }?.blocker == .theirLeftoversFirst(wednesday.date))
    }

    @Test func theSameDinnerOnTwoNightsIsNothingToTrade() {
        let monday = night(1, pick: .takeout), tuesday = night(2, pick: .takeout)
        #expect(options(monday, [monday, tuesday])[0].blocker == .sameDinner)
    }

    @Test func onlyAPlannedDinnerStillToComeAndNotEatenCanMove() {
        let planned = night(1, meal: chili)
        #expect(MoveDish.canMove(planned, today: sunday, away: [], logged: []))
        #expect(!MoveDish.canMove(night(1), today: sunday, away: [], logged: []), "an empty night has nothing to move")
        #expect(!MoveDish.canMove(night(-1, meal: chili), today: sunday, away: [], logged: []))
        #expect(!MoveDish.canMove(planned, today: sunday, away: [], logged: [planned.id]))
        #expect(!MoveDish.canMove(night(5, meal: chili, effort: .event), today: sunday, away: [], logged: []))
        #expect(MoveDish.canMove(night(1, meal: chili, locked: true), today: sunday, away: [], logged: []),
                "a locked dish moves, and takes its lock with it")
    }

    @Test func everyBlockerHasWordsOfItsOwn() {
        let all: [MoveDish.Blocker] = [.past, .logged, .event, .locked, .away, .leftoversNight, .leftoversFirst(sunday),
                                       .theirLeftoversFirst(sunday), .sameDinner]
        let words = all.map { MoveDish.reason($0, today: sunday) }
        #expect(Set(words).count == all.count)
        #expect(words.allSatisfy { !$0.isEmpty })
    }
}

struct MoveDishAllergyTests {
    @Test func theFlagsAreForWhoeverIsHomeOnTheNightItGoesTo() throws {
        let peanutty = LibraryMeal.fixture(name: "Pad thai", ingredients: ["peanuts"])
        let allergies = [MemberAllergies(memberID: nora, firstName: "Nora", allergens: [.peanuts])]
        let monday = night(1, meal: peanutty, home: [nora: false, owen: true])
        let tuesday = night(2, home: [nora: true, owen: true])
        let wednesday = night(3, home: [nora: false, owen: true])
        let there = MoveDish.allergyCheck(of: monday, on: tuesday, library: [peanutty], allergies: allergies, lookup: .loaded)
        #expect(!there.flags.isEmpty, "Nora is home Tuesday, so the dish is flagged where it's going")
        let elsewhere = MoveDish.allergyCheck(of: monday, on: wednesday, library: [peanutty], allergies: allergies, lookup: .loaded)
        #expect(elsewhere.flags.isEmpty)
    }

    @Test func aQuickPickHasNothingToFlag() {
        let monday = night(1, pick: .takeout)
        let check = MoveDish.allergyCheck(of: monday, on: night(2), library: [], allergies: [], lookup: .loaded)
        #expect(check == AllergyCheck())
    }

    @Test func aDishTheLibraryCantFindSaysItCouldntBeChecked() {
        let monday = night(1, meal: chili)
        let allergies = [MemberAllergies(memberID: nora, firstName: "Nora", allergens: [.peanuts])]
        let check = MoveDish.allergyCheck(of: monday, on: night(2), library: [], allergies: allergies, lookup: .loaded)
        #expect(check.note != nil, "the dish isn't in the library, so it can't be checked, and that's said")
    }
}

struct MoveDishRequestTests {
    @Test func itSendsWhatTheDeviceSawOnBothNightsNullsIncluded() throws {
        let monday = night(1, meal: chili), tuesday = night(2, pick: .takeout)
        let request = MoveDishRequest(from: monday, to: tuesday)
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(json["from_night"] as? String == monday.id.uuidString)
        #expect(json["to_night"] as? String == tuesday.id.uuidString)
        #expect(json["expected_from_meal"] as? String == chili.id.uuidString)
        #expect(json["expected_to_pick"] as? String == "takeout")
        #expect(json.keys.contains("expected_from_pick") && json["expected_from_pick"] is NSNull)
        #expect(json.keys.contains("expected_to_meal") && json["expected_to_meal"] is NSNull)
        #expect(json.count == 6)
    }
}

struct MoveDishSheetActionsTests {
    private func more(canPlan: Bool = true, canMove: Bool = true, offersRescue: Bool = false, canDouble: Bool = false) -> [TonightSheet.MoreAction] {
        TonightSheet.actions(canPlan: canPlan, isTonight: true, dishHasSteps: true, offersRescue: offersRescue, offersPoll: false,
                             canDouble: canDouble, isDoubled: false, canMove: canMove).more
    }

    @Test func moveIsUnderMoreForPlanners() {
        #expect(more() == [.move])
    }

    @Test func membersDontGetIt() {
        #expect(more(canPlan: false).isEmpty)
    }

    @Test func noMoveWhenTheNightCantMove() {
        #expect(more(canMove: false).isEmpty)
    }

    @Test func itSitsBetweenWhatCanWeMakeAndDoubleIt() {
        #expect(more(offersRescue: true, canDouble: true) == [.rescue, .move, .doubleIt])
    }
}

// MARK: - The store

@MainActor
struct MoveDishStoreTests {
    nonisolated private func week(_ nights: [WeekNight]) -> Week {
        Week(planID: UUID(), start: sunday, approvedAt: nil, nights: nights)
    }

    private func store(_ client: WeekClient) async -> WeekStore {
        let store = WeekStore(householdID: Household.sample.id, client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        return store
    }

    @Test func movingSendsWhatTheDeviceSawAndShowsWhatTheServerDid() async throws {
        let monday = night(1, meal: chili, locked: true), tuesday = night(2)
        let sent = Mutex<[MoveDishRequest]>([])
        let moved = Mutex(false)
        let afterMonday = WeekNight(id: monday.id, date: monday.date, effort: .normal, dinnerTime: "18:00", mealID: nil,
                                    mealName: nil, quickPick: nil, locked: false, attendance: monday.attendance)
        let afterTuesday = WeekNight(id: tuesday.id, date: tuesday.date, effort: .normal, dinnerTime: "18:00",
                                     mealID: chili.id, mealName: chili.name, quickPick: nil, locked: true,
                                     attendance: tuesday.attendance)
        let store = await store(.fake(week: { _, _ in
            moved.withLock { $0 } ? week([afterMonday, afterTuesday]) : week([monday, tuesday])
        }, moveDish: { request in
            sent.withLock { $0.append(request) }
            moved.withLock { $0 = true }
        }))

        #expect(await store.moveDish(from: monday.id, to: tuesday.id))
        #expect(sent.withLock { $0 } == [MoveDishRequest(from: monday, to: tuesday)])
        #expect(store.week?.nights[1].mealID == chili.id)
        #expect(store.week?.nights[1].locked == true, "the lock went with the dish")
        #expect(store.week?.nights[0].mealID == nil)
        #expect(store.errorMessage == nil)
    }

    @Test func aStalePhoneIsToldTheNightChangedAndShownTheLatest() async {
        let monday = night(1, meal: chili), tuesday = night(2)
        let saved = week([monday, tuesday])
        let store = await store(.fake(week: { _, _ in saved }, moveDish: { _ in
            throw PostgrestError(code: "FD001", message: "changed")
        }))
        #expect(await !store.moveDish(from: monday.id, to: tuesday.id))
        #expect(store.errorMessage?.contains("changed on another phone") == true)
        #expect(store.errorMessage?.contains("connection") == false)
    }

    @Test func aFamilyAwayThatNightGetsItsOwnWords() async {
        let monday = night(1, meal: chili), tuesday = night(2)
        let saved = week([monday, tuesday])
        let store = await store(.fake(week: { _, _ in saved }, moveDish: { _ in
            throw PostgrestError(code: "22023", message: "away")
        }))
        #expect(await !store.moveDish(from: monday.id, to: tuesday.id))
        #expect(store.errorMessage?.contains("away") == true)
        #expect(store.awayRefusals == 1)
    }

    @Test func aFreezerDishThatWasntMadeYetSaysSo() async {
        let monday = night(1, meal: chili), tuesday = night(2)
        let saved = week([monday, tuesday])
        let store = await store(.fake(week: { _, _ in saved }, moveDish: { _ in
            throw PostgrestError(code: "FD003", message: "not made")
        }))
        #expect(await !store.moveDish(from: monday.id, to: tuesday.id))
        #expect(store.errorMessage?.contains("wasn't made yet") == true)
    }

    @Test func aNightThisDeviceIsntShowingIsLeftAlone() async {
        let monday = night(1, meal: chili)
        let saved = week([monday])
        let calls = Mutex(0)
        let store = await store(.fake(week: { _, _ in saved }, moveDish: { _ in calls.withLock { $0 += 1 } }))
        #expect(await !store.moveDish(from: monday.id, to: UUID()))
        #expect(await !store.moveDish(from: monday.id, to: monday.id))
        #expect(calls.withLock { $0 } == 0)
    }

    @Test func noConnectionSaysConnection() async {
        let monday = night(1, meal: chili), tuesday = night(2)
        let saved = week([monday, tuesday])
        let store = await store(.fake(week: { _, _ in saved }, moveDish: { _ in throw URLError(.notConnectedToInternet) }))
        #expect(await !store.moveDish(from: monday.id, to: tuesday.id))
        #expect(store.errorMessage?.contains("connection") == true)
    }

    @Test func undoingAMoveAsksOnceAndReadsBothNightsBack() async {
        let monday = night(1, meal: chili), tuesday = night(2)
        let asked = Mutex<[Int64]>([])
        let undone = Mutex(false)
        let after = week([monday, tuesday])
        let before = week([night(1), night(2, meal: chili)])
        var client = WeekClient.fake(week: { _, _ in undone.withLock { $0 } ? after : before })
        client.undoPlanChange = { id in
            asked.withLock { $0.append(id) }
            undone.withLock { $0 = true }
        }
        let store = WeekStore(householdID: Household.sample.id, client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        let first = move(1, night: before.nights[1].id, before: .init(), after: .init(mealID: chili.id, mealName: "Chili"))
        let second = move(2, night: before.nights[0].id, before: .init(mealID: chili.id, mealName: "Chili"), after: .init())
        #expect(await store.undoChange(first, partner: second))
        #expect(asked.withLock { $0 } == [1])
        #expect(store.week?.nights[0].mealID == chili.id)
        #expect(store.week?.nights[1].mealID == nil)
        #expect(store.undoing.isEmpty)
    }
}

private let ann = UUID()
private let moment = Date(timeIntervalSince1970: 2_000_000_000)

private func move(_ id: Int64, kind: PlanChange.Kind = .move, night: UUID, on date: CalendarDay = sunday.adding(days: 1),
                  actor: UUID? = ann, before: PlanChange.Held, after: PlanChange.Held, afterLocked: Bool = false,
                  at: Date = moment) -> PlanChange {
    PlanChange(id: id, nightID: night, nightDate: date, actorID: actor, kind: kind, before: before, after: after,
               afterLocked: afterLocked, restorable: false, createdAt: at)
}

private let gmt: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

struct MoveDishActivityTests {
    private let chiliHeld = PlanChange.Held(mealID: chili.id, mealName: "Chili")
    private let tacosHeld = PlanChange.Held(mealID: tacos.id, mealName: "Tacos")
    private let nothing = PlanChange.Held()
    private let members = [Member.fixture(id: ann, firstName: "Ann", role: .planner)]

    private func line(_ entry: PlanActivity.Entry) -> String {
        PlanChangeText.line(entry, members: members, today: sunday, calendar: gmt)
    }

    @Test func aMoveIsOneEntryWithBothNights() {
        let monday = UUID(), tuesday = UUID()
        let changes = [
            move(2, night: monday, on: sunday.adding(days: 1), before: chiliHeld, after: nothing),
            move(1, night: tuesday, on: sunday.adding(days: 2), before: nothing, after: chiliHeld)
        ]
        let entries = PlanActivity.entries(changes)
        #expect(entries.count == 1)
        #expect(line(entries[0]) == "Ann moved Chili from Monday to Tuesday")
    }

    @Test func aTradeNamesBothNights() {
        let monday = UUID(), tuesday = UUID()
        let entries = PlanActivity.entries([
            move(2, night: tuesday, on: sunday.adding(days: 2), before: tacosHeld, after: chiliHeld),
            move(1, night: monday, on: sunday.adding(days: 1), before: chiliHeld, after: tacosHeld)
        ])
        #expect(line(entries[0]) == "Ann traded Monday and Tuesday")
    }

    @Test func anUndoOfAMoveIsOneEntryToo() {
        let entries = PlanActivity.entries([
            move(4, kind: .undoMove, night: UUID(), on: sunday.adding(days: 2), before: chiliHeld, after: nothing),
            move(3, kind: .undoMove, night: UUID(), on: sunday.adding(days: 1), before: nothing, after: chiliHeld)
        ])
        #expect(entries.count == 1)
        #expect(line(entries[0]) == "Ann put Monday and Tuesday back")
    }

    @Test func aMoveAndAPlainSwapAtTheSameInstantStaySeparate() {
        let entries = PlanActivity.entries([
            move(3, kind: .pick, night: UUID(), before: tacosHeld, after: chiliHeld),
            move(2, night: UUID(), before: chiliHeld, after: nothing),
            move(1, night: UUID(), before: nothing, after: chiliHeld)
        ])
        #expect(entries.count == 2)
    }

    @Test func eachNightsOwnLineSaysWhatHappenedThere() {
        let there = move(1, night: UUID(), before: nothing, after: chiliHeld)
        let gone = move(2, night: UUID(), before: chiliHeld, after: nothing)
        #expect(PlanChangeText.line(there, members: members, today: sunday, calendar: gmt) == "Ann moved Chili to Monday")
        #expect(PlanChangeText.line(gone, members: members, today: sunday, calendar: gmt) == "Ann moved Chili off Monday")
    }

    @Test func theButtonNamesBothNights() {
        let first = move(1, night: UUID(), on: sunday.adding(days: 3), before: nothing, after: chiliHeld)
        let second = move(2, night: UUID(), on: sunday.adding(days: 1), before: chiliHeld, after: nothing)
        #expect(PlanChangeText.undoMoveTitle(first, second, today: sunday, calendar: gmt) == "Undo: put Monday and Wednesday back")
    }
}

struct MoveDishCanUndoTests {
    private let monday = night(1), tuesday = night(2)
    private let home = LibraryMeal.fixture(id: chili.id, name: "Chili")

    /// Monday's chili went to Tuesday: Tuesday holds it now, Monday is empty.
    private func pair(afterLocked: Bool = false) -> (changes: [PlanChange], nights: [WeekNight]) {
        let there = move(2, night: tuesday.id, on: tuesday.date, before: .init(), after: .init(mealID: chili.id, mealName: "Chili"),
                         afterLocked: afterLocked)
        let gone = move(1, night: monday.id, on: monday.date, before: .init(mealID: chili.id, mealName: "Chili"), after: .init())
        var nowTuesday = tuesday
        nowTuesday.mealID = chili.id
        nowTuesday.locked = afterLocked
        return ([there, gone], [monday, nowTuesday])
    }

    private func can(_ changes: [PlanChange], _ nights: [WeekNight], logged: Set<UUID> = [], away: [AwayDates] = [],
                     library: [LibraryMeal]? = nil, today: CalendarDay = sunday) -> Bool {
        PlanActivity.canUndoMove(changes[0], among: changes, nights: nights, logged: logged, away: away, today: today,
                                 library: library ?? [home])
    }

    @Test func aMoveBothNightsStillShowCanBeUndoneFromEither() {
        let (changes, nights) = pair()
        #expect(can(changes, nights))
        #expect(PlanActivity.canUndoMove(changes[1], among: changes, nights: nights, logged: [], away: [], today: sunday, library: [home]))
    }

    @Test func notIfEitherNightHoldsSomethingElseNow() {
        var (changes, nights) = pair()
        nights[1].mealID = tacos.id
        #expect(!can(changes, nights))
        (changes, nights) = pair()
        nights[0].quickPick = .takeout
        #expect(!can(changes, nights))
    }

    @Test func notIfTheLockChanged() {
        let (changes, nights) = pair(afterLocked: true)
        var unlocked = nights
        unlocked[1].locked = false
        #expect(can(changes, nights))
        #expect(!can(changes, unlocked))
    }

    @Test func notIfEitherNightHasChangedSince() {
        var (changes, nights) = pair()
        changes.insert(move(9, kind: .pick, night: monday.id, before: .init(), after: .init(quickPick: .takeout)), at: 0)
        nights[0].quickPick = .takeout
        #expect(!PlanActivity.canUndoMove(changes[1], among: changes, nights: nights, logged: [], away: [], today: sunday, library: [home]))
    }

    @Test func notOnceEitherNightIsLoggedOrGoneByOrAway() {
        let (changes, nights) = pair()
        #expect(!can(changes, nights, logged: [tuesday.id]))
        #expect(!can(changes, nights, today: sunday.adding(days: 2)))
        #expect(!can(changes, nights, away: [AwayDates(from: monday.date, to: monday.date)]))
    }

    @Test func notIfTheDishItBringsBackHasLeftRotation() {
        let (changes, nights) = pair()
        #expect(!can(changes, nights, library: []))
    }

    @Test func notIfTheOtherNightsRowIsMissing() {
        let (changes, nights) = pair()
        #expect(!can([changes[0]], nights))
    }

    @Test func aPlainSwapIsNotAMove() {
        let swap = move(1, kind: .pick, night: tuesday.id, before: .init(), after: .init(mealID: chili.id, mealName: "Chili"))
        #expect(!PlanActivity.canUndoMove(swap, among: [swap], nights: [monday, tuesday], logged: [], away: [], today: sunday, library: [home]))
    }
}
