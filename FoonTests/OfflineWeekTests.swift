import Foundation
import SwiftData
import Synchronization
import Testing
@testable import Foon

/// This Week with no connection (#419): drawn from the phone's last pull, saying so, with the allergy flags still there.
@MainActor
struct OfflineWeekTests {
    private let household = UUID()
    private let sunday = CalendarDay(year: 2037, month: 11, day: 1)
    private let noRead = URLError(.notConnectedToInternet)
    private let owen = Member.fixture(firstName: "Owen")
    private let nora = Member.fixture(firstName: "Nora", ageGroup: .kid)
    private let mac = LibraryMeal.fixture(name: "Mac", ingredients: ["milk"])
    private let pulled = Date(timeIntervalSince1970: 2_000_000_000)

    private func snapshot(planID: UUID, nights: [NightRow], approved: Date? = nil) -> SyncSnapshot {
        SyncSnapshot(plan: PlanRow(id: planID, householdID: household, weekStart: sunday, approvedAt: approved, listStale: true),
                     nights: nights, listItems: [], items: [])
    }

    private func night(planID: UUID, offset: Int, meal: LibraryMeal? = nil, note: String? = nil,
                       home: [UUID: Bool] = [:], checkedIn: Set<UUID> = []) -> NightRow {
        NightRow(id: UUID(), planID: planID, date: sunday.adding(days: offset), effort: .rushed, dinnerTime: "18:00",
                 mealID: meal?.id, mealName: meal?.name, quickPick: meal == nil ? .takeout : nil, locked: true, note: note,
                 reason: "Haven't had it in 3 weeks", leftoversFrom: nil, stashItemID: nil,
                 attendance: home.map { PlanNightRow.Attendance(memberID: $0.key, expected: $0.value,
                                                                checkedInAt: checkedIn.contains($0.key) ? pulled : nil) },
                 jobPicks: ["dishes": owen.id.uuidString])
    }

    private func pulledService(_ container: ModelContainer, _ snap: SyncSnapshot) async -> SyncService {
        let service = SyncService(householdID: household, context: container.mainContext,
                                  client: .fake(snapshot: { snap }), today: { CalendarDay(year: 2037, month: 11, day: 2) })
        await service.pull()
        return service
    }

    private func offlineStore(_ service: SyncService?, client: WeekClient? = nil) -> WeekStore {
        let store = WeekStore(householdID: household, client: client ?? .fake(week: { _, _ in throw URLError(.notConnectedToInternet) },
                                                                              traditions: { _ in throw URLError(.notConnectedToInternet) }),
                              today: { sunday.adding(days: 1) })
        store.readOffline(from: service)
        return store
    }

    // MARK: - The cache

    @Test func aPullKeepsWhatTheWeekDrawsAndTheCopyRebuildsIt() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let rows = [night(planID: planID, offset: 0, meal: mac, note: "Soccer at 5", home: [owen.id: true, nora.id: false],
                          checkedIn: [owen.id]),
                    night(planID: planID, offset: 1)]
        let service = await pulledService(container, snapshot(planID: planID, nights: rows, approved: pulled))

        let copy = try #require(service.cachedWeek(start: sunday))
        #expect(copy.pulledAt != nil)
        #expect(copy.week.planID == planID)
        #expect(copy.week.approvedAt == pulled)
        #expect(copy.week.listStale)
        #expect(copy.week.nights.map(\.id) == rows.map(\.id), "in date order")
        let first = copy.week.nights[0]
        #expect(first.attendance == [owen.id: true, nora.id: false])
        #expect(first.checkedIn == [owen.id])
        #expect(first.note == "Soccer at 5")
        #expect(first.mealName == "Mac" && first.effort == .rushed && first.locked)
        #expect(first.reason == "Haven't had it in 3 weeks")
        #expect(first.jobPicks == [.dishes: owen.id])
        #expect(copy.week.nights[1].quickPick == .takeout)
    }

    @Test func onlyThePlansOwnWeekComesBack() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let service = await pulledService(container, snapshot(planID: planID, nights: [night(planID: planID, offset: 0)]))
        #expect(service.cachedWeek(start: sunday.adding(days: 7)) == nil, "next week isn't cached")
    }

    @Test func theNextPullReplacesTheCopyAndAServerClearedNoteLeaves() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID(), nightID = UUID()
        func snap(_ note: String?) -> SyncSnapshot {
            snapshot(planID: planID, nights: [NightRow(id: nightID, planID: planID, date: sunday, effort: .normal, dinnerTime: nil,
                                                       mealID: nil, mealName: nil, quickPick: nil, locked: false, note: note)])
        }
        let served = Mutex(snap("Nora has practice till 6"))
        let service = SyncService(householdID: household, context: container.mainContext,
                                  client: .fake(snapshot: { served.withLock { $0 } }),
                                  today: { CalendarDay(year: 2037, month: 11, day: 2) })
        await service.pull()
        #expect(service.cachedWeek(start: sunday)?.week.nights.first?.note == "Nora has practice till 6")
        served.withLock { $0 = snap(nil) }
        await service.pull()
        let after = try #require(service.cachedWeek(start: sunday))
        #expect(after.week.nights.map(\.id) == [nightID])
        #expect(after.week.nights.first?.note == nil)
    }

    @Test func signingOutAndDeletingTheHouseholdWipeTheCopy() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let service = await pulledService(container, snapshot(planID: planID, nights: [night(planID: planID, offset: 0, note: "Hi")]))
        #expect(service.cachedWeek(start: sunday) != nil)
        try SyncService.clearCache(in: container.mainContext)
        #expect(service.cachedWeek(start: sunday) == nil)
        #expect(try container.mainContext.fetch(FetchDescriptor<CachedNight>()).isEmpty)
    }

    @Test func anotherHouseholdsWeekIsDroppedWhenAServiceStarts() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        _ = await pulledService(container, snapshot(planID: planID, nights: [night(planID: planID, offset: 0)]))
        let other = SyncService(householdID: UUID(), context: container.mainContext, client: .fake(snapshot: {
            SyncSnapshot(plan: nil, nights: [], listItems: [], items: [])
        }))
        #expect(other.cachedWeek(start: sunday) == nil)
        #expect(try container.mainContext.fetch(FetchDescriptor<CachedPlan>()).isEmpty)
    }

    // MARK: - An older store

    @Test func aWeekSavedBeforeTheCopyWasKeptOpensWithoutIt() throws {
        let folder = URL.temporaryDirectory.appending(path: "foon-week-copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "cache.store")
        let planID = UUID(), nightID = UUID()
        do {
            let older = Schema([BeforeCopy.CachedPlan.self, BeforeCopy.CachedNight.self, CachedListItem.self, CachedItem.self,
                                PendingChange.self, CachedReminders.self, NotificationRecord.self])
            let container = try ModelContainer(for: older, configurations: ModelConfiguration(schema: older, url: url))
            let context = ModelContext(container)
            context.insert(BeforeCopy.CachedPlan(id: planID, householdID: household, weekStart: sunday.isoString))
            context.insert(BeforeCopy.CachedNight(id: nightID, planID: planID, householdID: household, date: sunday.isoString))
            try context.save()
        }
        let container = try ModelContainer(for: SyncService.schema,
                                           configurations: ModelConfiguration(schema: SyncService.schema, url: url))
        let service = SyncService(householdID: household, context: ModelContext(container), client: .fake(snapshot: {
            SyncSnapshot(plan: nil, nights: [], listItems: [], items: [])
        }))
        let copy = try #require(service.cachedWeek(start: sunday))
        #expect(copy.pulledAt == nil, "its time is unknown, and says so")
        #expect(copy.week.nights.map(\.id) == [nightID])
        #expect(copy.week.nights[0].attendance.isEmpty)
        #expect(copy.week.nights[0].note == nil)
        #expect(!copy.week.listStale)
    }

    @Test func aQueryWithoutTheNewColumnsStillReads() throws {
        let json = """
        {"id": "00000000-0000-0000-0000-0000000000b1", "plan_id": "00000000-0000-0000-0000-0000000000b2",
         "date": "2026-11-02", "effort": "normal", "locked": false, "meals": null}
        """
        let row = try JSONDecoder().decode(NightRow.self, from: Data(json.utf8))
        #expect(row.attendance.isEmpty && row.reason == nil && row.jobPicks == nil)
        let plan = try JSONDecoder().decode(PlanRow.self, from: Data("""
        {"id": "00000000-0000-0000-0000-0000000000b2", "household_id": "00000000-0000-0000-0000-0000000000b3",
         "week_start": "2026-11-01", "approved_at": null}
        """.utf8))
        #expect(plan.listStale == nil)
    }

    // MARK: - The week store

    @Test func withNoSignalTheWeekDrawsFromTheLastPullAndSaysWhen() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let service = await pulledService(container, snapshot(planID: planID, nights: [
            night(planID: planID, offset: 1, meal: mac, note: "Dinner at Grandma's", home: [owen.id: true, nora.id: true])]))
        let store = offlineStore(service)
        await store.load(settings: HouseholdSettings())
        #expect(store.isShowingLastRead)
        #expect(store.offlineAsOf == service.cachedWeek(start: sunday)?.pulledAt)
        #expect(store.errorMessage == nil)
        #expect(store.hasLoaded)
        let card = try #require(store.cards(members: [owen, nora]).first)
        #expect(card.attendance.map(\.firstName) == ["Owen", "Nora"])
        #expect(card.note == "Dinner at Grandma's")
    }

    @Test func withNothingCachedItStillSaysItCouldntLoad() async {
        let store = offlineStore(nil)
        await store.load(settings: HouseholdSettings())
        #expect(!store.isShowingLastRead)
        #expect(store.errorMessage != nil)
    }

    @Test func nextWeekIsntCachedSoItSaysItCouldntLoad() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let service = await pulledService(container, snapshot(planID: planID, nights: [night(planID: planID, offset: 0)]))
        let store = offlineStore(service)
        store.showingNextWeek = true
        await store.load(settings: HouseholdSettings())
        #expect(!store.isShowingLastRead && store.week == nil && store.errorMessage != nil)
    }

    @Test func aFailureThatIsntTheConnectionIsStillAnError() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let service = await pulledService(container, snapshot(planID: planID, nights: [night(planID: planID, offset: 0)]))
        let store = offlineStore(service, client: .fake(week: { _, _ in throw URLError(.badServerResponse) }))
        await store.load(settings: HouseholdSettings())
        #expect(!store.isShowingLastRead)
        #expect(store.errorMessage != nil)
    }

    @Test func aWeekAlreadyReadStaysOnScreenWithItsOwnTimeWhenTheNextReadFails() async throws {
        let planID = UUID()
        let week = Week(planID: planID, start: sunday, approvedAt: nil, nights: [
            WeekNight(id: UUID(), date: sunday.adding(days: 1), effort: .normal, mealID: nil, mealName: nil, quickPick: .takeout,
                      locked: false, attendance: [owen.id: true])])
        let online = Mutex(true)
        let read = Date(timeIntervalSince1970: 1_900_000_000)
        let store = WeekStore(householdID: household, client: .fake(week: { _, _ in
            if online.withLock({ $0 }) { return week }
            throw URLError(.notConnectedToInternet)
        }), today: { sunday.adding(days: 1) }, now: { read })
        await store.load(settings: HouseholdSettings())
        #expect(!store.isShowingLastRead && store.offlineAsOf == nil)
        online.withLock { $0 = false }
        await store.load(settings: HouseholdSettings())
        #expect(store.isShowingLastRead)
        #expect(store.offlineAsOf == read)
        #expect(store.week == week)
        #expect(store.errorMessage == nil)
        online.withLock { $0 = true }
        await store.load(settings: HouseholdSettings())
        #expect(!store.isShowingLastRead && store.offlineAsOf == nil, "a fresh read clears it")
    }

    @Test func aChangeThatCouldntSaveIsntLeftOnScreenAsIfItHad() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let row = night(planID: planID, offset: 1, home: [owen.id: true])
        let service = await pulledService(container, snapshot(planID: planID, nights: [row]))
        let store = offlineStore(service, client: .fake(week: { _, _ in throw URLError(.notConnectedToInternet) },
                                                        setEffort: { _, _ in throw URLError(.notConnectedToInternet) }))
        await store.load(settings: HouseholdSettings())
        #expect(store.week?.nights[0].effort == .rushed)
        await store.setEffort(.full, nightID: row.id)
        #expect(store.week?.nights[0].effort == .rushed, "back to what the phone last read")
        #expect(store.errorMessage?.contains("Check your connection") == true)
        #expect(store.isShowingLastRead)
    }

    // MARK: - Allergy flags

    private func allergyTexts(_ store: WeekStore, library: LibraryStore, night: WeekNight) -> [String] {
        WeekStore.planCard(for: night, nights: store.week?.nights ?? [], members: [], library: library.meals,
                           allergies: library.allergies, settings: HouseholdSettings(), today: sunday, minuteNow: 0,
                           lookup: store.lookup(library.lookup))
            .badges.compactMap { badge in
                switch badge {
                case .allergy(let text), .allergyUnchecked(let text): text
                default: nil
                }
            }
    }

    private func milkLibrary() async -> LibraryStore {
        let mac = mac, nora = nora
        let library = LibraryStore(householdID: household, client: .fake(
            meals: { _ in [mac] }, allergies: { _ in [AllergyRow(memberID: nora.id, allergen: .milk, customText: nil)] }))
        await library.load(members: [owen, nora])
        return library
    }

    @Test func offlineTheCardKeepsItsFlagForWhoWasHomeAndSaysItMayBeOutOfDate() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let row = night(planID: planID, offset: 1, meal: mac, home: [owen.id: true, nora.id: true])
        let service = await pulledService(container, snapshot(planID: planID, nights: [row]))
        let library = await milkLibrary()
        #expect(library.lookup == .loaded)

        let cachedWeek = try #require(service.cachedWeek(start: sunday)).week
        let fresh = offlineStore(nil, client: .fake(week: { _, _ in cachedWeek }))
        await fresh.load(settings: HouseholdSettings())
        let freshNight = try #require(fresh.week?.nights.first)
        #expect(allergyTexts(fresh, library: library, night: freshNight) == ["Contains milk (Nora)"], "online: just the flag")

        let offline = offlineStore(service)
        await offline.load(settings: HouseholdSettings())
        let offlineNight = try #require(offline.week?.nights.first)
        #expect(allergyTexts(offline, library: library, night: offlineNight)
                == ["Contains milk (Nora)", AllergyMatcher.outOfDateNote])
    }

    @Test func offlineANightWithNoraAwayIsFlaggedForNoOneAndStillSaysItMayBeOld() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let row = night(planID: planID, offset: 1, meal: mac, home: [owen.id: true, nora.id: false])
        let service = await pulledService(container, snapshot(planID: planID, nights: [row]))
        let library = await milkLibrary()
        let offline = offlineStore(service)
        await offline.load(settings: HouseholdSettings())
        let offlineNight = try #require(offline.week?.nights.first)
        #expect(allergyTexts(offline, library: library, night: offlineNight) == [AllergyMatcher.outOfDateNote])
    }

    @Test func aDishTheLibraryCantFindSaysItCouldntCheckOffline() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let row = night(planID: planID, offset: 1, meal: mac, home: [nora.id: true])
        let service = await pulledService(container, snapshot(planID: planID, nights: [row]))
        let library = LibraryStore(householdID: household, client: .fake(meals: { _ in [] }))
        await library.load(members: [nora])
        let offline = offlineStore(service)
        await offline.load(settings: HouseholdSettings())
        let texts = allergyTexts(offline, library: library, night: try #require(offline.week?.nights.first))
        #expect(texts.count == 1, "never silently clean")
    }

    // MARK: - What a failed save puts back

    private func twoNightWeek(planID: UUID) -> Week {
        Week(planID: planID, start: sunday, approvedAt: nil, nights: [1, 2].map { offset in
            WeekNight(id: UUID(), date: sunday.adding(days: offset), effort: .normal, dinnerTime: nil, mealID: nil, mealName: nil,
                      quickPick: .takeout, locked: false, attendance: [owen.id: true])
        })
    }

    /// Pull at 5:00; a swap at 5:05 saved; the lock at 5:30 fails offline: tonight keeps the saved dish, not the 5:00 one.
    @Test func aFailedSaveKeepsWhatAnEarlierSaveTookNotTheOlderPull() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let service = await pulledService(container, snapshot(planID: planID, nights: [night(planID: planID, offset: 1)]))
        let week = twoNightWeek(planID: planID)
        let online = Mutex(true)
        let store = WeekStore(householdID: household, client: .fake(week: { _, _ in
            if online.withLock({ $0 }) { return week }
            throw URLError(.notConnectedToInternet)
        }, setEffort: { _, _ in }, setLocked: { _, _ in throw URLError(.notConnectedToInternet) }),
                              today: { sunday.adding(days: 1) }, now: { .now.addingTimeInterval(3_600) })
        store.readOffline(from: service)
        await store.load(settings: HouseholdSettings())
        let tonight = week.nights[0].id
        await store.setEffort(.full, nightID: tonight)
        #expect(store.week?.nights[0].effort == .full)
        online.withLock { $0 = false }
        await store.toggleLock(nightID: tonight)
        #expect(store.week?.nights[0].effort == .full, "the saved change stays, though the phone's pull is older")
        #expect(store.week?.nights[0].locked == false, "the unsaved lock doesn't")
        #expect(store.isShowingLastRead)
    }

    @Test func aFailedSaveWithNoCopyStillTakesTheUnsavedTapOffTheScreen() async throws {
        let week = twoNightWeek(planID: UUID())
        let online = Mutex(true)
        let store = WeekStore(householdID: household, client: .fake(week: { _, _ in
            if online.withLock({ $0 }) { return week }
            throw URLError(.notConnectedToInternet)
        }, setEffort: { _, _ in throw URLError(.notConnectedToInternet) }), today: { sunday.adding(days: 1) })
        await store.load(settings: HouseholdSettings())
        online.withLock { $0 = false }
        await store.setEffort(.full, nightID: week.nights[0].id)
        #expect(store.week == week)
        #expect(store.isShowingLastRead && store.offlineAsOf != nil)
    }

    @Test func aCopyNewerThanTheLastReadWins() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let service = await pulledService(container, snapshot(planID: planID, nights: [night(planID: planID, offset: 1)]))
        let stale = twoNightWeek(planID: UUID())
        let online = Mutex(true)
        let store = WeekStore(householdID: household, client: .fake(week: { _, _ in
            if online.withLock({ $0 }) { return stale }
            throw URLError(.notConnectedToInternet)
        }), today: { sunday.adding(days: 1) }, now: { Date(timeIntervalSince1970: 1_000) })
        store.readOffline(from: service)
        await store.load(settings: HouseholdSettings())
        online.withLock { $0 = false }
        await store.load(settings: HouseholdSettings())
        #expect(store.week?.planID == planID, "the pull is newer than that read")
    }

    // MARK: - Sheets

    @Test func aSwapRowOnTheCachedWeekSaysItMayBeOutOfDate() async throws {
        let container = try SyncService.inMemoryContainer()
        let planID = UUID()
        let row = night(planID: planID, offset: 1, home: [nora.id: true])
        let service = await pulledService(container, snapshot(planID: planID, nights: [row]))
        let library = await milkLibrary()
        let offline = offlineStore(service)
        await offline.load(settings: HouseholdSettings())
        let shown = try #require(offline.week?.nights.first)
        let check = SwapRow.allergyCheck(mac, on: shown, library: library.meals, allergies: library.allergies,
                                         lookup: offline.lookup(library.lookup))
        #expect(check.note == AllergyMatcher.outOfDateNote)
        #expect(check.texts.contains("Contains milk (Nora)"))
    }

    /// Every screen in the week reads the library's lookup through the store, so none shows a flag from the cached week
    /// without the note.
    @Test func noWeekScreenReadsTheRawLookup() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Foon/Features/Week")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("lookup: library.lookup"), "\(file.lastPathComponent) passes the raw lookup")
        }
    }

    @Test func theLookupIsUntouchedWhenTheWeekIsFresh() {
        let store = offlineStore(nil)
        for lookup in [LibraryLookup.loaded, .loading, .retrying, .failed] { #expect(store.lookup(lookup) == lookup) }
    }
}

/// `CachedPlan` and `CachedNight` as they were before #419 kept the week's copy: same entity names and every other attribute, so a
/// store written with them carries the old hashes. Keep in step with the real ones minus the added attributes.
private enum BeforeCopy {
    @Model
    final class CachedPlan {
        @Attribute(.unique) var id: UUID
        var householdID: UUID
        var weekStart: String
        var approvedAt: Date?

        init(id: UUID, householdID: UUID, weekStart: String) {
            self.id = id
            self.householdID = householdID
            self.weekStart = weekStart
        }
    }

    @Model
    final class CachedNight {
        @Attribute(.unique) var id: UUID
        var householdID: UUID
        var planID: UUID
        var date: String
        var effortRaw = NightEffort.normal.rawValue
        var dinnerTime: String?
        var mealID: UUID?
        var mealName: String?
        var quickPickRaw: String?
        var locked = false
        var note: String?

        init(id: UUID, planID: UUID, householdID: UUID, date: String) {
            self.id = id
            self.planID = planID
            self.householdID = householdID
            self.date = date
        }
    }
}
