import Foundation
import Supabase
import Synchronization
import Testing
@testable import Foon

@MainActor
struct RenameHouseholdTests {
    private let me = UUID()

    private struct Sent: Equatable {
        let household: UUID
        let name: String
        let emoji: String?
    }

    private final class Sends: Sendable {
        private let list = Mutex<[Sent]>([])
        var all: [Sent] { list.withLock { $0 } }
        func add(_ sent: Sent) { list.withLock { $0.append(sent) } }
    }

    /// A store for `me`, with whatever the server answers to a rename and a record of what was sent.
    private func store(
        _ role: MemberRole, owner: Bool = false, answer: @escaping @Sendable () throws -> Void = {}
    ) async -> (store: HouseholdStore, sent: Sends, household: Household) {
        let household = Household(id: UUID(), name: "The Smiths", emoji: "🌮", owner: owner ? me : UUID())
        let sent = Sends()
        let member = Member.fixture(householdID: household.id, firstName: "Ann", role: role, userID: me)
        let store = HouseholdStore(userID: me, client: .fake(
            myHousehold: { household },
            members: { _ in [member] },
            renameHousehold: { id, name, emoji in
                sent.add(Sent(household: id, name: name, emoji: emoji))
                try answer()
            }
        ))
        await store.load()
        return (store, sent, household)
    }

    @Test func aPlannerRenamesAndTheNewNameShowsAtOnce() async {
        let (store, sent, household) = await store(.planner)
        #expect(await store.renameHousehold(to: "  The Joneses ", emoji: "🍝"))
        #expect(sent.all == [Sent(household: household.id, name: "The Joneses", emoji: "🍝")], "the trimmed name is what's sent")
        #expect(store.household?.name == "The Joneses")
        #expect(store.household?.emoji == "🍝")
        #expect(store.errorMessage == nil)
    }

    @Test func theOwnerRenamesEvenBeforeTheirProfileLoads() async {
        let household = Household(id: UUID(), name: "The Smiths", emoji: nil, owner: me)
        let sent = Mutex(0)
        let store = HouseholdStore(userID: me, client: .fake(
            myHousehold: { household }, renameHousehold: { _, _, _ in sent.withLock { $0 += 1 } }
        ))
        await store.load()
        #expect(store.canRenameHousehold)
        #expect(await store.renameHousehold(to: "The Joneses", emoji: nil))
        #expect(sent.withLock { $0 } == 1)
        #expect(store.household?.emoji == nil, "no emoji stays none")
    }

    @Test func aMemberWhoDoesntPlanCantAndTheServerIsNotAsked() async {
        let (store, sent, _) = await store(.member)
        #expect(!store.canRenameHousehold)
        #expect(await store.renameHousehold(to: "The Joneses", emoji: "🍝") == false)
        #expect(sent.all.isEmpty)
        #expect(store.household?.name == "The Smiths")
    }

    @Test func aBlankOrTooLongNameIsRefusedBeforeItIsSent() async {
        let (store, sent, _) = await store(.planner)
        for bad in ["", "   \n ", String(repeating: "x", count: 51)] {
            #expect(await store.renameHousehold(to: bad, emoji: "🌮") == false)
            #expect(store.errorMessage != nil, "says why")
        }
        #expect(sent.all.isEmpty)
        #expect(store.household?.name == "The Smiths")
        #expect(await store.renameHousehold(to: String(repeating: "x", count: 50), emoji: "🌮"), "50 fits, as in setup")
    }

    @Test func changingNothingSendsNothing() async {
        let (store, sent, _) = await store(.planner)
        #expect(await store.renameHousehold(to: " The Smiths ", emoji: "🌮"))
        #expect(sent.all.isEmpty)
    }

    @Test func theServerSayingNoKeepsTheOldNameAndSaysWhy() async {
        let (store, _, _) = await store(.planner) { throw PostgrestError(code: "42501", message: "only a planner renames the household") }
        #expect(await store.renameHousehold(to: "The Joneses", emoji: "🍝") == false)
        #expect(store.household?.name == "The Smiths")
        #expect(store.household?.emoji == "🌮")
        #expect(store.errorMessage?.contains("planner") == true)
    }

    @Test func aNameTheServerCountsLongerSaysTheLimitNotTheConnection() async {
        let (store, _, _) = await store(.planner) { throw PostgrestError(code: "22023", message: "a household name is 1 to 50 characters") }
        #expect(await store.renameHousehold(to: String(repeating: "👨‍👩‍👧", count: 20), emoji: "🌮") == false)
        #expect(store.household?.name == "The Smiths")
        #expect(store.errorMessage == "A household name is 1 to 50 characters.")
    }

    @Test func aDroppedConnectionKeepsTheOldNameAndSaysToTryAgain() async {
        let (store, _, _) = await store(.planner) { throw URLError(.notConnectedToInternet) }
        #expect(await store.renameHousehold(to: "The Joneses", emoji: "🍝") == false)
        #expect(store.household?.name == "The Smiths")
        #expect(store.errorMessage?.contains("connection") == true)
    }

    @Test func theInviteTextCarriesTheNewName() async {
        let (store, _, _) = await store(.planner)
        _ = await store.renameHousehold(to: "The Joneses", emoji: nil)
        let message = InviteCode.shareMessage(householdName: store.household?.name ?? "", firstName: "Owen", code: "JONES-7KQ4-M9XP")
        #expect(message.contains("The Joneses"))
        #expect(!message.contains("The Smiths"))
    }

    @Test func theEmojiGridIsSetupsEightAndKeepsAnEmojiItDoesntHave() {
        #expect(Household.emojiChoices.count == 8)
        #expect(Household.emojiChoices.first == "🏡")
        let usual = Household(id: UUID(), name: "A", emoji: "🌮", owner: nil)
        #expect(usual.emojiOptions == Household.emojiChoices)
        let sample = Household(id: UUID(), name: "A", emoji: "🧪", owner: nil)
        #expect(sample.emojiOptions == ["🧪"] + Household.emojiChoices, "the one it has stays pickable")
        let none = Household(id: UUID(), name: "A", emoji: nil, owner: nil)
        #expect(none.emojiOptions == Household.emojiChoices)
    }
}
