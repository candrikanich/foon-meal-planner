import Foundation
import SwiftData
import Synchronization
import Testing
@testable import Foon

/// "Let the family know" also tells the planners at home that someone couldn't find something (#405). The change carries
/// no item and no note: the server's words name only the shopper, and the list has the rest.
@MainActor
struct CouldntFindPushTests {
    private let household = UUID(), beef = UUID(), quickLine = UUID()

    nonisolated private var snapshot: SyncSnapshot {
        SyncSnapshot(plan: nil, nights: [],
                     listItems: [ListItemRow(id: UUID(), householdID: household, itemID: beef, list: .weekly,
                                             urgency: .whenever, source: .plan, note: nil, checkedAt: nil, quantity: "1 lb")],
                     items: [ItemRow(id: beef, householdID: household, canonicalName: "Beef", category: .meatSeafood,
                                     keepOnHand: false, stockState: nil, note: nil)])
    }

    /// PostgREST finds the function by its argument names.
    @Test func theCallNamesEveryArgument() throws {
        let params = TellFamilyCouldntFindParams(targetHousehold: household, tappedAt: .now)
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(params)) as? [String: Any]
        #expect(Set(body?.keys.map { $0 } ?? []) == ["target_household", "tapped_at"])
    }

    @Test func aQueuedTellSurvivesBeingStored() throws {
        let change = OfflineChange.tellFamilyCouldntFind(householdID: household,
                                                         tappedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let decoded = try JSONDecoder().decode(OfflineChange.self, from: JSONEncoder().encode(change))
        #expect(decoded == change)
    }

    /// In the store with no signal: Couldn't find it, the note, then the tell, in that order. Nothing is lost, and the push
    /// goes once the phone is back, not before the note it points to.
    @Test func theTellQueuesAfterTheNoteAndGoesOnceWhenBackOnline() async throws {
        let container = try SyncService.inMemoryContainer()
        let online = Mutex(false)
        let sent = Mutex<[OfflineChange]>([])
        let service = SyncService(householdID: household, context: container.mainContext, client: .fake(
            snapshot: { snapshot },
            send: { change in
                guard online.withLock({ $0 }) else { throw URLError(.notConnectedToInternet) }
                sent.withLock { $0.append(change) }
            }
        ))
        await service.pull()
        let lines = try container.mainContext.fetch(FetchDescriptor<CachedListItem>())
        let items = try container.mainContext.fetch(FetchDescriptor<CachedItem>())
        let entry = try #require(ListEntry.entries(lines: lines, items: items).first)
        await service.perform(ListBoard.couldntFind(entry, householdID: household, newLineID: quickLine))
        await service.addToList(itemID: beef, list: .quick, note: "They were out; got corn tortillas")
        let tap = Date(timeIntervalSince1970: 1_800_000_000)
        await service.perform(.tellFamilyCouldntFind(householdID: household, tappedAt: tap))
        #expect(service.pendingCount == 3)
        #expect(sent.withLock { $0 }.isEmpty, "nothing went out while offline")

        online.withLock { $0 = true }
        await service.replayPending()
        await service.replayPending()
        let replayed = sent.withLock { $0 }
        #expect(replayed.count == 3)
        #expect(replayed.last == .tellFamilyCouldntFind(householdID: household, tappedAt: tap),
                "the tell is last, once, with the time of the tap")
        #expect(service.pendingCount == 0)
    }

    private func sentWhenOnline(_ container: ModelContainer, _ run: (SyncService) async -> Void) async throws -> [OfflineChange] {
        let sent = Mutex<[OfflineChange]>([])
        let service = SyncService(householdID: household, context: container.mainContext, client: .fake(
            snapshot: { snapshot }, send: { change in sent.withLock { $0.append(change) } }))
        await service.pull()
        await run(service)
        return sent.withLock { $0 }
    }

    private func isTell(_ change: OfflineChange?) -> Bool {
        if case .tellFamilyCouldntFind = change { return true }
        return false
    }

    @Test func aNoteIsAddedThenTheFamilyIsTold() async throws {
        let sent = try await sentWhenOnline(try SyncService.inMemoryContainer()) {
            await $0.letFamilyKnow(itemID: beef, typed: " They were out ", existingNote: nil)
        }
        #expect(sent.count == 2)
        guard case .addToList(_, _, .quick, _, _, let note, _, _, _, nil) = sent[0] else { Issue.record("the note first"); return }
        #expect(note == "They were out")
        #expect(isTell(sent.last))
    }

    @Test func noNoteStillTellsTheFamily() async throws {
        let sent = try await sentWhenOnline(try SyncService.inMemoryContainer()) {
            await $0.letFamilyKnow(itemID: beef, typed: "  \n ", existingNote: nil)
        }
        #expect(sent.count == 1 && isTell(sent.first), "no note added, one tell")
    }

    @Test func aFullLineStillTellsTheFamilyAndKeepsItsAllergyNote() async throws {
        let allergy = "Allergy: " + String(repeating: "x", count: 380)
        #expect(!ListNotes.fits("They were out", after: allergy))
        #expect(ListNotes.noteToAdd("They were out", after: allergy) == nil)
        let sent = try await sentWhenOnline(try SyncService.inMemoryContainer()) {
            await $0.letFamilyKnow(itemID: beef, typed: "They were out", existingNote: allergy)
        }
        #expect(sent.count == 1 && isTell(sent.first), "the note isn't added, so nothing can cut the allergy note")
    }

    @Test func theTellChangesNothingOnThisPhone() async throws {
        let container = try SyncService.inMemoryContainer()
        let service = SyncService(householdID: household, context: container.mainContext,
                                  client: .fake(snapshot: { snapshot }, send: { _ in }))
        await service.pull()
        let before = try container.mainContext.fetch(FetchDescriptor<CachedListItem>()).map(\.note)
        await service.perform(.tellFamilyCouldntFind(householdID: household, tappedAt: .now))
        #expect(try container.mainContext.fetch(FetchDescriptor<CachedListItem>()).map(\.note) == before)
    }
}
