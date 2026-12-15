import Foundation
import Testing
@testable import Foon

private let sunday = CalendarDay(year: 2026, month: 12, day: 13)

private func nights(_ first: Int, _ last: Int) -> AwayDates {
    AwayDates(from: sunday.adding(days: first), to: sunday.adding(days: last))
}

/// Away dates per person (#404): the list, who may change it, and what the screen says. What the dates do to the nights
/// (out of attendance, hand answers kept) is the server's, and pgTAP's (99_member_away_dates).
@MainActor
struct MemberAwayTests {
    private let ann = Member.fixture(firstName: "Ann", guardian: true, role: .planner, userID: UUID())
    private let ben = Member.fixture(firstName: "Ben", guardian: true, userID: UUID())
    private let cleo = Member.fixture(firstName: "Cleo", userID: UUID())
    private let nora = Member.fixture(firstName: "Nora", ageGroup: .kid)
    private let gone = Member.fixture(firstName: "Sam", ageGroup: .kid, status: .removed)

    @Test func aRowReadsAsAStretchOfNights() throws {
        let id = UUID(), member = UUID()
        let json = #"{"id": "\#(id)", "member_id": "\#(member)", "first_night": "2026-12-20", "last_night": "2026-12-27"}"#
        let read = try JSONDecoder().decode(MemberAway.self, from: Data(json.utf8))
        #expect(read.id == id)
        #expect(read.memberID == member)
        #expect(read.nights == AwayDates(from: CalendarDay(year: 2026, month: 12, day: 20), to: CalendarDay(year: 2026, month: 12, day: 27)))
        #expect(read.nights.contains(CalendarDay(year: 2026, month: 12, day: 27)), "both nights count")
    }

    @Test func aRowThatEndsBeforeItStartsIsRefused() {
        let json = #"{"id": "\#(UUID())", "member_id": "\#(UUID())", "first_night": "2026-12-20", "last_night": "2026-12-19"}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(MemberAway.self, from: Data(json.utf8)) }
    }

    @Test func aPlannerSetsAnyoneStillInTheFamily() {
        for member in [ann, ben, cleo, nora] {
            #expect(MemberAway.mayEdit(member, me: ann, isPlanner: true, isParent: true), "\(member.firstName)")
        }
        #expect(!MemberAway.mayEdit(gone, me: ann, isPlanner: true, isParent: true), "nobody sets dates for someone removed")
    }

    @Test func anAdultSetsOnlyTheirOwn() {
        #expect(MemberAway.mayEdit(cleo, me: cleo, isPlanner: false, isParent: false))
        #expect(!MemberAway.mayEdit(ben, me: cleo, isPlanner: false, isParent: false))
        #expect(!MemberAway.mayEdit(nora, me: cleo, isPlanner: false, isParent: false), "a kid's are a parent's")
    }

    @Test func aParentSetsTheirKidsAndTheirOwnButNotAnotherAdults() {
        #expect(MemberAway.mayEdit(nora, me: ben, isPlanner: false, isParent: true))
        #expect(MemberAway.mayEdit(ben, me: ben, isPlanner: false, isParent: true))
        #expect(!MemberAway.mayEdit(cleo, me: ben, isPlanner: false, isParent: true))
    }

    @Test func aKidCantSetTheirOwn() {
        #expect(!MemberAway.mayEdit(nora, me: nora, isPlanner: false, isParent: false))
    }

    @Test func upcomingDropsEndedStretchesAndRemovedPeopleAndSortsTheRest() {
        let later = MemberAway(id: UUID(), memberID: ann.id, nights: nights(10, 12))
        let sooner = MemberAway(id: UUID(), memberID: nora.id, nights: nights(2, 3))
        let tonightIsLast = MemberAway(id: UUID(), memberID: ben.id, nights: nights(-2, 0))
        let over = MemberAway(id: UUID(), memberID: ann.id, nights: nights(-5, -1))
        let removed = MemberAway(id: UUID(), memberID: gone.id, nights: nights(2, 3))
        let stranger = MemberAway(id: UUID(), memberID: UUID(), nights: nights(2, 3))
        let shown = MemberAway.upcoming([later, over, removed, sooner, stranger, tonightIsLast],
                                        members: [ann, ben, nora, gone], today: sunday)
        #expect(shown.map(\.away) == [tonightIsLast, sooner, later], "its last night is still ahead tonight")
        #expect(shown.map(\.member.firstName) == ["Ben", "Nora", "Ann"])
    }

    @Test func twoPeopleOnTheSameNightsSortByName() {
        let one = MemberAway(id: UUID(), memberID: nora.id, nights: nights(2, 3))
        let other = MemberAway(id: UUID(), memberID: ann.id, nights: nights(2, 3))
        #expect(MemberAway.upcoming([one, other], members: [ann, nora], today: sunday).map(\.member.firstName) == ["Ann", "Nora"])
    }

    @Test func aStretchNamesThePerson() {
        let stretch = MemberAway(id: UUID(), memberID: nora.id, nights: nights(2, 3))
        #expect(stretch.summary(for: nora, today: sunday) == "Nora, Dec 15 to Dec 16")
    }

    @Test func theConfirmationSaysWhoIsLeftOffAndThatHandAnswersStay() {
        let message = MemberAway.confirmation(nights(2, 4), for: nora, today: sunday)
        #expect(message.contains("3 nights"))
        #expect(message.contains("Nora"))
        #expect(message.contains("already answered by hand"))
        #expect(message.contains("Dinners stay planned"), "a person's trip never clears the plan")
        #expect(MemberAway.confirmation(nights(2, 2), for: nora, today: sunday).contains("1 night."))
    }

    // MARK: - The store

    private func store(
        memberAway: @escaping @Sendable (UUID) async throws -> [MemberAway] = { _ in [] },
        addMemberAway: @escaping @Sendable (UUID, AwayDates) async throws -> MemberAway = { _, _ in throw URLError(.unknown) },
        removeMemberAway: @escaping @Sendable (UUID) async throws -> Void = { _ in }
    ) async -> HouseholdStore {
        let household = Household(id: UUID(), name: "The Smiths", emoji: nil, owner: ann.userID)
        let members = [ann, ben, cleo, nora]
        let store = HouseholdStore(userID: ann.userID ?? UUID(), client: .fake(
            myHousehold: { household }, members: { _ in members },
            memberAway: memberAway, addMemberAway: addMemberAway, removeMemberAway: removeMemberAway
        ))
        await store.load()
        return store
    }

    @Test func theFamilyLoadsWithEveryonesStretches() async {
        let stretch = MemberAway(id: UUID(), memberID: nora.id, nights: nights(2, 3))
        let store = await store(memberAway: { _ in [stretch] })
        #expect(store.memberAway.stretches == [stretch])
    }

    @Test func aFailedLoadKeepsWhatWasThere() async {
        let stretch = MemberAway(id: UUID(), memberID: nora.id, nights: nights(2, 3))
        let calls = Counter()
        let store = await store(memberAway: { _ in
            if await calls.next() == 1 { return [stretch] }
            throw URLError(.notConnectedToInternet)
        })
        await store.refreshQuietly()
        #expect(store.memberAway.stretches == [stretch])
    }

    @Test func addingAStretchShowsItAndSendsTheDatesForThatPerson() async {
        let sent = Counter()
        let store = await store(addMemberAway: { memberID, dates in
            #expect(memberID == nora.id)
            #expect(dates == nights(2, 3))
            _ = await sent.next()
            return MemberAway(id: UUID(), memberID: memberID, nights: dates)
        })
        #expect(await store.memberAway.add(nights(2, 3), for: nora))
        #expect(store.memberAway.stretches.map(\.memberID) == [nora.id])
        #expect(store.memberAway.errorMessage == nil)
        #expect(await sent.next() == 2)
    }

    @Test func aFailedAddSaysSoAndShowsNothing() async {
        let store = await store(addMemberAway: { _, _ in throw URLError(.notConnectedToInternet) })
        #expect(await !store.memberAway.add(nights(2, 3), for: nora))
        #expect(store.memberAway.stretches.isEmpty)
        #expect(store.memberAway.errorMessage != nil)
    }

    @Test func removingAStretchTakesItOffTheList() async {
        let mine = MemberAway(id: UUID(), memberID: cleo.id, nights: nights(2, 3))
        let theirs = MemberAway(id: UUID(), memberID: nora.id, nights: nights(5, 6))
        let removed = Counter()
        let store = await store(memberAway: { _ in [mine, theirs] }, removeMemberAway: { id in
            #expect(id == mine.id)
            _ = await removed.next()
        })
        #expect(await store.memberAway.remove(mine, for: cleo))
        #expect(store.memberAway.stretches == [theirs])
    }

    @Test func aFailedRemoveKeepsTheStretch() async {
        let stretch = MemberAway(id: UUID(), memberID: nora.id, nights: nights(2, 3))
        let store = await store(memberAway: { _ in [stretch] }, removeMemberAway: { _ in throw URLError(.timedOut) })
        #expect(await !store.memberAway.remove(stretch, for: nora))
        #expect(store.memberAway.stretches == [stretch])
        #expect(store.memberAway.errorMessage != nil)
    }

    @Test func eachPersonSeesWhoseDatesTheyCanSet() async {
        let asPlanner = await store()
        #expect(asPlanner.membersWithAwayDatesTheyCanSet.map(\.firstName).sorted() == ["Ann", "Ben", "Cleo", "Nora"])
    }
}

private actor Counter {
    private var count = 0
    func next() -> Int {
        count += 1
        return count
    }
}
