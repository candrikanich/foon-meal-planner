import Foundation
import SwiftData
import Synchronization
import Testing
@testable import Foon

/// Opening Foon with no signal (#428): the household and who's in it stay on the phone between launches, so a cold start
/// offline opens This Week from the copy. Names, emoji and roles only: no allergies, consents or anything else about a person.
@MainActor
struct HouseholdCopyTests {
    private let me = UUID()
    private let householdID = UUID()
    private let container: ModelContainer
    private let ann: Member
    private let nora: Member

    init() throws {
        container = try SyncService.inMemoryContainer()
        let householdID = householdID
        ann = .fixture(householdID: householdID, firstName: "Ann", avatar: "🦉", guardian: true, role: .planner, userID: me)
        nora = .fixture(householdID: householdID, firstName: "Nora", avatar: "🐢", ageGroup: .kid, status: .away,
                        awayUntil: CalendarDay(year: 2026, month: 12, day: 20), userID: UUID())
    }

    private var context: ModelContext { container.mainContext }
    private var copy: HouseholdCopy { HouseholdCopy(context: context) }

    private var household: Household {
        var settings = HouseholdSettings()
        settings.timeZone = "America/Chicago"
        settings.weekStart = 6
        settings.foodRules = [FoodRule(avoid: .pork, nights: .fridays)]
        settings.missingEquipment = [.slowCooker]
        return Household(id: householdID, name: "The Smiths", emoji: "🌮", owner: me, settings: settings)
    }

    private func store(_ client: HouseholdClient, copy attached: Bool = true) -> HouseholdStore {
        let store = HouseholdStore(userID: me, client: client)
        if attached { store.copy = copy }
        return store
    }

    private func online(members: [Member]? = nil) -> HouseholdClient {
        let household = household
        let people = members ?? [ann, nora]
        return .fake(myHousehold: { household }, members: { _ in people })
    }

    private var offline: HouseholdClient {
        .fake(myHousehold: { throw URLError(.notConnectedToInternet) }, members: { _ in throw URLError(.notConnectedToInternet) })
    }

    // MARK: Opening from the copy

    @Test func aColdLaunchWithNoSignalOpensFromTheLastLoad() async {
        await store(online()).load()
        let cold = store(offline)
        await cold.load()
        #expect(cold.household != nil, "the household opens, not the failure screen")
        #expect(cold.household?.name == "The Smiths")
        #expect(cold.household?.emoji == "🌮")
        #expect(cold.household?.owner == me)
        #expect(cold.isShowingCopy)
        #expect(cold.errorMessage == nil)
        #expect(cold.members.map(\.firstName) == ["Ann", "Nora"])
        #expect(cold.members.map(\.avatar) == ["🦉", "🐢"])
        #expect(cold.me?.role == .planner, "who you are decides what you're offered")
        #expect(cold.members.map(\.ageGroup) == [.adult, .kid])
        #expect(cold.members.map(\.status) == [.active, .away])
        #expect(cold.canManagePeople)
    }

    @Test func theCopyKeepsWhatThisWeekNeedsToFindTheWeek() async {
        await store(online()).load()
        let cold = store(offline)
        await cold.load()
        let settings = cold.household?.planningSettings
        #expect(settings?.timeZone == "America/Chicago")
        #expect(settings?.weekStart == 6)
    }

    @Test func aFailureThatIsntOfflineStillShowsTheFailure() async {
        await store(online()).load()
        let cold = store(.fake(myHousehold: { throw URLError(.badServerResponse) }))
        await cold.load()
        #expect(cold.phase == .failed)
        #expect(cold.errorMessage != nil)
    }

    @Test func withNoCopyOfflineStillFails() async {
        let cold = store(offline)
        await cold.load()
        #expect(cold.phase == .failed)
        #expect(!cold.isShowingCopy)
    }

    @Test func someoneElsesCopyIsNeverUsed() async {
        await store(online()).load()
        let other = HouseholdStore(userID: UUID(), client: offline)
        other.copy = copy
        await other.load()
        #expect(other.phase == .failed)
    }

    @Test func aHouseholdStillBeingSetUpIsNotCopied() async {
        var settings = household.planningSettings
        settings.onboarded = false
        let unfinished = Household(id: householdID, name: "The Smiths", emoji: nil, owner: me, settings: settings)
        await store(.fake(myHousehold: { unfinished }, members: { _ in [] })).load()
        #expect(copy.read(for: me) == nil)
    }

    @Test func reconnectingBringsTheRealHouseholdBack() async {
        await store(online()).load()
        let reconnecting = Mutex(false)
        let household = household
        let grace = Member.fixture(householdID: householdID, firstName: "Grace", role: .planner)
        let family = [ann, nora, grace]
        let cold = store(.fake(
            myHousehold: {
                if !reconnecting.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
                return household
            },
            members: { _ in family }))
        await cold.load()
        #expect(cold.isShowingCopy)

        reconnecting.withLock { $0 = true }
        await cold.refreshQuietly()
        #expect(!cold.isShowingCopy)
        #expect(cold.members.map(\.firstName) == ["Ann", "Nora", "Grace"])
        #expect(cold.household?.planningSettings.foodRules.count == 1, "the real settings, not the copy's")
        #expect(copy.read(for: me)?.members.map(\.firstName) == ["Ann", "Nora", "Grace"], "and the copy catches up")
    }

    @Test func aQuietRefreshThatFailsKeepsWhatIsShown() async {
        let live = store(online())
        await live.load()
        let offlineNow = HouseholdStore(userID: me, client: offline)
        offlineNow.copy = copy
        await offlineNow.load()
        await offlineNow.refreshQuietly()
        #expect(offlineNow.isShowingCopy)
        #expect(offlineNow.members.count == 2)
    }

    @Test func aMemberAddedOrChangedHereIsInTheCopy() async {
        var client = online()
        let renamed = Member.fixture(id: nora.id, householdID: householdID, firstName: "Nori", avatar: "🐢", ageGroup: .kid,
                                     userID: nora.userID)
        client.updateMember = { _, _ in renamed }
        let live = store(client)
        await live.load()
        var draft = MemberDraft(nora)
        draft.firstName = "Nori"
        #expect(await live.save(draft, editing: nora))
        #expect(copy.read(for: me)?.members.map(\.firstName) == ["Ann", "Nori"])
    }

    @Test func renamingTheHouseholdIsInTheCopy() async {
        var client = online()
        client.renameHousehold = { _, _, _ in }
        let live = store(client)
        await live.load()
        #expect(await live.renameHousehold(to: "The Joneses", emoji: "🏡"))
        #expect(copy.read(for: me)?.household.name == "The Joneses")
        #expect(copy.read(for: me)?.household.emoji == "🏡")
    }

    @Test func theServerSayingThereIsNoHouseholdNeverOpensTheCopy() async {
        await store(online()).load()
        var client = HouseholdClient.fake(myHousehold: { nil })
        client.accessHold = { throw URLError(.notConnectedToInternet) }
        let removed = store(client)
        await removed.load()
        #expect(removed.phase == .failed, "not knowing about a hold is a failure, never the old family")
        #expect(!removed.isShowingCopy)
        #expect(copy.read(for: me) == nil, "the server said they have none, so nothing of the old one stays")
    }

    @Test func planningWaitsForTheRealHouseholdAndFoodRules() async {
        await store(online()).load()
        let reconnecting = Mutex(false)
        let household = household
        let family = [ann, nora]
        let cold = store(.fake(
            myHousehold: {
                if !reconnecting.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
                return household
            },
            members: { _ in family }))
        await cold.load()
        #expect(!(await cold.settledForPlanning()), "still the copy: its default settings would ignore the family's rules")
        #expect(cold.isShowingCopy)

        reconnecting.withLock { $0 = true }
        #expect(await cold.settledForPlanning())
        #expect(cold.household?.planningSettings.foodRules.count == 1)
        #expect(cold.members.first { $0.id == nora.id }?.awayUntil != nil, "away dates are the real ones")
    }

    @Test func aHouseholdFromTheServerIsAlwaysSettled() async {
        let live = store(online())
        await live.load()
        #expect(await live.settledForPlanning())
    }

    // MARK: No allergy data

    /// The copy's tables hold exactly these columns. Adding one fails here, so what goes on the phone is decided on purpose.
    @Test func theCopyHoldsOnlyNamesEmojiRolesAndWhatTheWeekNeeds() {
        func columns(_ name: String) -> Set<String> {
            let entity = SyncService.schema.entities.first { $0.name == name }
            return Set((entity?.attributes.map(\.name) ?? []) + (entity?.relationships.map(\.name) ?? []))
        }
        #expect(columns("CachedMember") == ["id", "householdID", "firstName", "avatar", "ageGroupRaw", "guardian", "roleRaw",
                                             "statusRaw", "userID", "position"])
        #expect(columns("CachedHousehold") == ["id", "userID", "name", "emoji", "ownerID", "timeZone", "weekStart"])
    }

    @Test func noAllergyConsentOrScheduleDataIsWrittenToTheCopy() async throws {
        await store(online()).load()
        let people = try context.fetch(FetchDescriptor<CachedMember>())
        let households = try context.fetch(FetchDescriptor<CachedHousehold>())
        #expect(people.count == 2)
        #expect(households.count == 1)
        let everything = (people.map { String(describing: Mirror(reflecting: $0).children.map { "\($0.label ?? "")=\($0.value)" }) }
            + households.map { String(describing: Mirror(reflecting: $0).children.map { "\($0.label ?? "")=\($0.value)" }) })
            .joined(separator: " ").lowercased()
        for word in ["allerg", "consent", "peanut", "gluten", "milk", "usuallyaway", "attendance", "awayuntil", "notification",
                     "foodrule", "equipment", "email"] {
            #expect(!everything.contains(word), "the copy mentions \(word)")
        }
    }

    /// Reading the copy gives back a household with the default for everything else: nothing about food or people comes from it.
    @Test func theCopyReadsBackWithEverythingElseAtItsDefault() async {
        await store(online()).load()
        let read = copy.read(for: me)
        var expected = HouseholdSettings()
        expected.timeZone = "America/Chicago"
        expected.weekStart = 6
        #expect(read?.household.planningSettings == expected)
        #expect(read?.members.allSatisfy { $0.awayUntil == nil && $0.attendanceDefaults == nil && $0.notificationPrefs == nil } == true)
    }

    // MARK: Wiping

    @Test func signingOutWipesTheCopy() async throws {
        await store(online()).load()
        try SyncService.clearCache(in: context)
        #expect(copy.read(for: me) == nil)
        #expect(try context.fetch(FetchDescriptor<CachedMember>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<CachedHousehold>()).isEmpty)
    }

    @Test func deletingTheHouseholdWipesTheCopy() async {
        var client = online()
        client.deleteHousehold = {}
        let live = store(client)
        await live.load()
        #expect(await live.deleteHousehold())
        #expect(copy.read(for: me) == nil)
    }

    @Test func deletingAKidDropsThatMembersRowAtOnce() async {
        var client = online()
        client.deleteKid = { _ in }
        let live = store(client)
        await live.load()
        let kid = nora
        #expect(await live.deleteKid(kid))
        #expect(copy.read(for: me)?.members.map(\.firstName) == ["Ann"])
    }

    @Test func withdrawingConsentDropsThatMembersRowAtOnce() async {
        var client = online()
        client.revokeParentalConsent = { _ in }
        let live = store(client)
        await live.load()
        let kid = nora
        #expect(await live.withdrawConsent(kid))
        #expect(copy.read(for: me)?.members.map(\.firstName) == ["Ann"])
    }

    @Test func aKidWhoseDeleteWasRefusedStaysInTheCopy() async {
        var client = online()
        client.deleteKid = { _ in throw URLError(.notConnectedToInternet) }
        let live = store(client)
        await live.load()
        let kid = nora
        #expect(!(await live.deleteKid(kid)))
        #expect(copy.read(for: me)?.members.count == 2)
    }

    @Test func anotherHouseholdsCopyGoesWhenThisOneSyncs() async throws {
        await store(online()).load()
        _ = SyncService(householdID: UUID(), context: context, client: .fake(snapshot: {
            SyncSnapshot(plan: nil, nights: [], listItems: [], items: [])
        }))
        #expect(copy.read(for: me) == nil)
    }
}
