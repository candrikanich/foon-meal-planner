import Foundation
import Synchronization
import SwiftData
import Testing
@testable import Foon

/// "Let the family know" after Couldn't find it (#405): a short note on the quick-list line.
struct FamilyNoteTests {
    @Test func theNoteIsAtMost120CharactersAndAlwaysFitsTheLineNote() {
        #expect(ListNotes.familyNoteLimit == 120)
        #expect(ListNotes.familyNoteLimit < ListNotes.limit)
    }

    @Test func aNoteIsTrimmedAndSingleLine() {
        #expect(ListNotes.familyNote("  They were out; got corn tortillas \n") == "They were out; got corn tortillas")
        #expect(ListNotes.familyNote("Out of stock.\nGot the other kind.") == "Out of stock. Got the other kind.")
    }

    @Test func nothingTypedIsNoNote() {
        #expect(ListNotes.familyNote("") == nil)
        #expect(ListNotes.familyNote("  \n ") == nil)
    }

    @Test func aLongNoteIsCutAt120WithoutSplittingACharacter() throws {
        let long = String(repeating: "a", count: 119) + "👨‍👩‍👧" + "tail"
        let note = try #require(ListNotes.familyNote(long))
        #expect(note.count == 120)
        #expect(note.hasSuffix("👨‍👩‍👧"))
        #expect(ListNotes.familyNote(String(repeating: "b", count: 500))?.count == 120)
    }

    @Test func theNoteJoinsWhyTheLineIsThere() {
        let why = "Couldn't find it last trip"
        #expect(ListNotes.merged(existing: why, incoming: "They were out; got corn tortillas")
                == "They were out; got corn tortillas; \(why)", "the newest first, and the line keeps saying why")
    }

    @Test func stackedFamilyNotesNeverCutTheAllergyNote() throws {
        let allergy = "Check: dairy (Nora)"
        var line: String? = ListNotes.merged(existing: allergy, incoming: "Couldn't find it last trip")
        var added = 0
        while true {
            let note = "Trip \(added): " + String(repeating: "x", count: 100)
            guard ListNotes.fits(note, after: line) else { break }
            line = ListNotes.merged(existing: line, incoming: note)
            added += 1
            #expect(added < 10, "it must stop")
        }
        #expect(added >= 2, "a few notes fit before it's full")
        let final = try #require(line)
        #expect(final.count <= ListNotes.limit)
        #expect(final.contains(allergy), "the oldest text is whole")
        #expect(final.contains("Couldn't find it last trip"))
        #expect(final.hasSuffix("Couldn't find it last trip; " + allergy), "the older text stays at the end, uncut")
    }

    @Test func aNoteThatWouldCrowdOutTheLineIsRefused() {
        let existing = String(repeating: "a", count: 300)
        #expect(!ListNotes.fits(String(repeating: "b", count: 120), after: existing))
        #expect(ListNotes.fits("short", after: existing))
        #expect(ListNotes.fits("anything", after: nil))
        #expect(ListNotes.fits("aaa", after: existing), "already said, nothing added")
    }

    @Test func theRowOffersItOnlyWhileItIsSetAsideForNextTime() {
        let item = UUID()
        let line = ListEntry(lineID: UUID(), itemID: item, name: "Tortillas", list: .quick, urgency: .whenever, quantity: nil,
                             lineNote: "Couldn't find it last trip", itemNote: nil, category: .bakery, checkedAt: nil,
                             keepOnHand: false)
        let board = ListBoard.store([line], tripStart: .distantPast, skipped: [line.lineID])
        #expect(board.nextTime.map(\.itemID) == [item], "the rows the offer sits on")
        #expect(ListBoard.store([line], tripStart: .distantPast, skipped: []).nextTime.isEmpty)
    }
}

@MainActor
struct FamilyNoteSyncTests {
    private let household = UUID(), beef = UUID(), weeklyLine = UUID(), quickLine = UUID()

    nonisolated private var snapshot: SyncSnapshot {
        SyncSnapshot(plan: nil, nights: [],
                     listItems: [ListItemRow(id: weeklyLine, householdID: household, itemID: beef, list: .weekly,
                                             urgency: .whenever, source: .plan, note: nil, checkedAt: nil, quantity: "1 lb")],
                     items: [ItemRow(id: beef, householdID: household, canonicalName: "Beef", category: .meatSeafood,
                                     keepOnHand: false, stockState: nil, note: nil)])
    }

    /// In the store with no signal: Couldn't find it, then the note. Both queue in order, and the line shows both at once.
    @Test func theNoteQueuesWithTheTripAndShowsAtOnce() async throws {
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
        let note = try #require(ListNotes.familyNote("They were out; got corn tortillas"))
        await service.addToList(itemID: beef, list: .quick, note: note)

        let quick = try container.mainContext.fetch(FetchDescriptor<CachedListItem>())
        #expect(quick.count == 1, "one quick line, not two")
        #expect(quick.first?.note == "They were out; got corn tortillas; Couldn't find it last trip")
        #expect(sent.withLock { $0 }.isEmpty, "nothing went out while offline")

        online.withLock { $0 = true }
        await service.replayPending()
        let replayed = sent.withLock { $0 }
        #expect(replayed.count == 2, "the move, then the note, in the order they were made")
        guard case .addToList(_, _, .quick, _, _, let sentNote, _, _, _, nil) = try #require(replayed.last) else {
            Issue.record("the note is an add to the quick list")
            return
        }
        #expect(sentNote == note)
    }
}
