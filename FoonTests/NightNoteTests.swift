import Foundation
import Supabase
import Synchronization
import Testing
@testable import Foon

private let sunday = CalendarDay(year: 2037, month: 11, day: 1)
private let tuesday = sunday.adding(days: 2)
private let ann = Member.fixture(firstName: "Ann", role: .planner)
private let dee = Member.fixture(firstName: "Dee", role: .member)
private let gmt: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private func night(note: String? = nil, on date: CalendarDay = tuesday, id: UUID = UUID()) -> WeekNight {
    WeekNight(id: id, date: date, effort: .normal, locked: false, attendance: [:], note: note)
}

private func noteChange(_ id: Int64 = 1, kind: PlanChange.Kind = .note, night: UUID = UUID(), before: String? = nil,
                        after: String? = "Dinner at Grandma's", actor: UUID? = dee.id) -> PlanChange {
    PlanChange(id: id, nightID: night, nightDate: tuesday, actorID: actor, kind: kind, beforeNote: before, afterNote: after,
               afterLocked: false, restorable: false, createdAt: Date(timeIntervalSince1970: 2_000_000_000))
}

private func line(_ change: PlanChange) -> String {
    PlanChangeText.line(change, members: [ann, dee], today: sunday, calendar: gmt)
}

struct NightNoteRulesTests {
    @Test func theLimitIsOneTwentyLikeTheServers() {
        #expect(NightNote.maxLength == 120)
    }

    @Test func wordsAreTrimmedAndBlankMeansNoNote() {
        #expect(NightNote.cleaned("  Dinner at Grandma's \n") == "Dinner at Grandma's")
        #expect(NightNote.cleaned("   \n ") == nil)
        #expect(NightNote.cleaned("") == nil)
    }

    @Test func remainingCountsWhatIsLeftAndGoesNegativeOver() {
        #expect(NightNote.remaining("") == 120)
        #expect(NightNote.remaining(String(repeating: "a", count: 120)) == 0)
        #expect(NightNote.remaining(String(repeating: "a", count: 125)) == -5)
    }

    @Test func lengthCountsScalarsTheWayPostgresCountsCharacters() {
        // A family emoji is one Character but five scalars, and the server's char_length says five.
        #expect("👨‍👩‍👧".count == 1)
        #expect(NightNote.length("👨‍👩‍👧") == 5)
    }

    @Test func clampingKeepsTheFirstHundredTwentyAndNeverSplitsACharacter() {
        let long = String(repeating: "a", count: 130)
        #expect(NightNote.clamped(long).count == 120)
        let family = String(repeating: "a", count: 117) + "👨‍👩‍👧"
        let clamped = NightNote.clamped(family)
        #expect(NightNote.length(clamped) <= 120)
        #expect(clamped == String(repeating: "a", count: 117), "the family emoji would take it to 122, so it's left off whole")
        #expect(NightNote.clamped("short") == "short")
    }

    @Test func aNoteCanBeChangedFromTonightOnButNotOnANightThatIsOver() {
        #expect(NightNote.canEdit(night(on: sunday), today: sunday))
        #expect(NightNote.canEdit(night(on: sunday.adding(days: 1)), today: sunday))
        #expect(!NightNote.canEdit(night(on: sunday), today: sunday.adding(days: 1)))
    }
}

struct NightNoteActivityTests {
    @Test func addingANoteSaysWhoAndWhatItSays() {
        #expect(line(noteChange()) == "Dee added a note to Tuesday: Dinner at Grandma's")
    }

    @Test func changingANoteSaysWhatItSaysNow() {
        #expect(line(noteChange(before: "Dinner at Grandma's", after: "Dinner at Nana's")) == "Dee changed the note on Tuesday to: Dinner at Nana's")
    }

    @Test func removingANoteSaysSo() {
        #expect(line(noteChange(before: "Dinner at Grandma's", after: nil)) == "Dee removed the note from Tuesday")
    }

    @Test func anUndoSaysSoAndNamesWhoDidIt() {
        #expect(line(noteChange(kind: .noteUndo, actor: ann.id)) == "Ann undid the note on Tuesday")
    }

    @Test func aNoteChangeIsNeverOneOfABuildsNights() {
        let build = PlanChange(id: 1, nightID: UUID(), nightDate: tuesday, actorID: ann.id, kind: .pick, afterLocked: false,
                               restorable: true, createdAt: Date(timeIntervalSince1970: 2_000_000_000))
        #expect(PlanActivity.entries([noteChange(2, actor: ann.id), build]).count == 2)
    }

    @Test func aNoteAfterASwapLeavesTheSwapUndoable() {
        let id = UUID()
        let swap = PlanChange(id: 1, nightID: id, nightDate: tuesday, actorID: ann.id, kind: .pick, afterLocked: false,
                              restorable: true, createdAt: Date(timeIntervalSince1970: 2_000_000_000))
        let note = noteChange(2, night: id)
        #expect(PlanActivity.newestPickChange(in: [note, swap])?.id == 1)
        #expect(PlanActivity.newestPickChange(in: [note]) == nil)
    }

    @Test func anyoneCanTakeBackTheNewestNoteWhileTheNightStillHoldsIt() {
        let id = UUID()
        let change = noteChange(3, night: id)
        let held = night(note: "Dinner at Grandma's", id: id)
        #expect(PlanActivity.canUndoNote([change], on: held, today: sunday)?.id == 3)
    }

    @Test func notIfTheNoteChangedSince() {
        let id = UUID()
        #expect(PlanActivity.canUndoNote([noteChange(3, night: id)], on: night(note: "Something else", id: id), today: sunday) == nil)
    }

    @Test func notAnUndoOfAnUndoAndNotWhenTheNewestNoteEntryIsAnUndo() {
        let id = UUID()
        let undone = noteChange(4, kind: .noteUndo, night: id, before: "Dinner at Grandma's", after: nil)
        #expect(PlanActivity.canUndoNote([undone, noteChange(3, night: id)], on: night(id: id), today: sunday) == nil)
    }

    @Test func notOnceTheNightIsOver() {
        let id = UUID()
        #expect(PlanActivity.canUndoNote([noteChange(3, night: id)], on: night(note: "Dinner at Grandma's", on: sunday, id: id),
                                         today: sunday.adding(days: 1)) == nil)
    }

    @Test func theUndoButtonSaysWhereItGoes() {
        #expect(PlanChangeText.undoNoteTitle(noteChange()) == "Undo: remove the note")
        #expect(PlanChangeText.undoNoteTitle(noteChange(before: "Earlier")) == "Undo: back to the earlier note")
    }

    @Test func aNoteEntryDecodesFromTheServersRow() throws {
        let json = """
        {"id": 9, "night_id": "00000000-0000-0000-0000-0000000000f0", "actor_member_id": null, "kind": "note",
         "linked_date": null, "before_meal_id": null, "before_quick_pick": null, "after_meal_id": null,
         "after_quick_pick": null, "before_note": null, "after_note": "Dinner at Grandma's", "after_locked": false,
         "restorable": false, "created_at": "2037-11-01T12:00:00Z", "plan_nights": {"date": "2037-11-03"},
         "before_meal": null, "after_meal": null}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let change = try decoder.decode(PlanChange.self, from: Data(json.utf8))
        #expect(change.kind == .note)
        #expect(change.afterNote == "Dinner at Grandma's")
        #expect(change.beforeNote == nil)
    }
}

struct NightNoteRowTests {
    @Test func theNightReadsTheNoteFromTheServersRow() throws {
        let json = """
        {"id": "00000000-0000-0000-0000-0000000000f0", "date": "2037-11-03", "effort": "normal", "dinner_time": "18:00:00",
         "meal_id": null, "quick_pick": null, "locked": false, "reason": null, "leftovers_from": null, "stash_item_id": null,
         "note": "Nora has practice till 6", "meals": null, "night_attendance": []}
        """
        let row = try JSONDecoder().decode(PlanNightRow.self, from: Data(json.utf8))
        #expect(row.night.note == "Nora has practice till 6")
        #expect(PlanNightRow.columns.contains("note,"))
    }

    @Test func aRowFromBeforeTheColumnExistedHasNone() throws {
        let json = """
        {"id": "00000000-0000-0000-0000-0000000000f0", "date": "2037-11-03", "effort": "normal", "dinner_time": null,
         "meal_id": null, "quick_pick": null, "locked": false, "reason": null, "leftovers_from": null, "stash_item_id": null,
         "meals": null, "night_attendance": []}
        """
        #expect(try JSONDecoder().decode(PlanNightRow.self, from: Data(json.utf8)).night.note == nil)
    }
}

@MainActor
struct NightNoteCardTests {
    @Test func theCardCarriesTheNoteUnderTheDish() {
        let card = WeekStore.card(for: night(note: "Dinner at Grandma's"), members: [ann])
        #expect(card.note == "Dinner at Grandma's")
    }

    @Test func theNoteStaysWhenTheDishChanges() {
        var held = night(note: "Dinner at Grandma's")
        held.mealID = UUID()
        held.mealName = "Tacos"
        let swapped = night(note: held.note, id: held.id)
        #expect(WeekStore.card(for: held, members: []).note == WeekStore.card(for: swapped, members: []).note)
    }

    @Test func aNightWithNoNoteHasNoneOnItsCard() {
        #expect(WeekStore.card(for: night(), members: []).note == nil)
    }

    @Test func voiceOverReadsTheNote() {
        let card = WeekStore.card(for: night(note: "Dinner at Grandma's"), members: [])
        let summary = DayCardText.accessibilitySummary(card, today: sunday, calendar: gmt)
        #expect(summary.contains("Note: Dinner at Grandma's"))
    }
}

@MainActor
struct NightNoteStoreTests {
    private let id = UUID()

    private func week(note: String? = nil) -> Week {
        Week(planID: UUID(), start: sunday, nights: [night(note: note, id: id)])
    }

    @Test func aNoteIsShownAtOnceAndSentTrimmed() async {
        let sent = Mutex<[String?]>([])
        var client = WeekClient.fake(week: { _, _ in nil })
        client.setNote = { _, note in sent.withLock { $0.append(note) } }
        let existing = week()
        client.week = { _, _ in existing }
        let store = WeekStore(householdID: UUID(), client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        #expect(await store.setNote("  Dinner at Grandma's ", nightID: id))
        #expect(store.week?.nights[0].note == "Dinner at Grandma's")
        #expect(sent.withLock { $0 } == ["Dinner at Grandma's"])
    }

    @Test func aBlankNoteRemovesIt() async {
        let sent = Mutex<[String?]>([])
        var client = WeekClient.fake()
        let existing = week(note: "Dinner at Grandma's")
        client.week = { _, _ in existing }
        client.setNote = { _, note in sent.withLock { $0.append(note) } }
        let store = WeekStore(householdID: UUID(), client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        #expect(await store.setNote("   ", nightID: id))
        #expect(store.week?.nights[0].note == nil)
        #expect(sent.withLock { $0 } == [nil])
    }

    @Test func theSameWordsSendNothing() async {
        let calls = Mutex(0)
        var client = WeekClient.fake()
        let existing = week(note: "Dinner at Grandma's")
        client.week = { _, _ in existing }
        client.setNote = { _, _ in calls.withLock { $0 += 1 } }
        let store = WeekStore(householdID: UUID(), client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        #expect(await store.setNote("Dinner at Grandma's ", nightID: id))
        #expect(calls.withLock { $0 } == 0)
    }

    @Test func moreThanTheLimitIsNotSent() async {
        let calls = Mutex(0)
        var client = WeekClient.fake()
        let existing = week()
        client.week = { _, _ in existing }
        client.setNote = { _, _ in calls.withLock { $0 += 1 } }
        let store = WeekStore(householdID: UUID(), client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        #expect(await !store.setNote(String(repeating: "a", count: 121), nightID: id))
        #expect(calls.withLock { $0 } == 0)
        #expect(store.week?.nights[0].note == nil)
    }

    @Test func aRefusedNoteShowsTheServersNightAndSaysWhy() async {
        var client = WeekClient.fake()
        let existing = week()
        client.week = { _, _ in existing }
        client.setNote = { _, _ in throw PostgrestError(code: "FD030", message: "over") }
        let store = WeekStore(householdID: UUID(), client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        #expect(await !store.setNote("Too late", nightID: id))
        #expect(store.errorMessage == "That night's over, so its note can't change.")
        #expect(store.week?.nights[0].note == nil, "back to what the server holds")
    }

    @Test func aDroppedConnectionSaysSoAndKeepsTheServersNote() async {
        var client = WeekClient.fake()
        let existing = week(note: "Dinner at Grandma's")
        client.week = { _, _ in existing }
        client.setNote = { _, _ in throw URLError(.notConnectedToInternet) }
        let store = WeekStore(householdID: UUID(), client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        #expect(await !store.setNote("Dinner at Nana's", nightID: id))
        #expect(store.errorMessage?.contains("connection") == true)
        #expect(store.week?.nights[0].note == "Dinner at Grandma's")
    }

    @Test func undoAsksTheServerThenShowsWhatItRead() async {
        let holding = Mutex<String?>("Dinner at Grandma's")
        let asked = Mutex<[Int64]>([])
        var client = WeekClient.fake()
        client.week = { [id] _, _ in Week(planID: UUID(), start: sunday, nights: [night(note: holding.withLock { $0 }, id: id)]) }
        client.undoNote = { changeID in
            asked.withLock { $0.append(changeID) }
            holding.withLock { $0 = nil }
        }
        let store = WeekStore(householdID: UUID(), client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        #expect(await store.undoNote(noteChange(5, night: id)))
        #expect(asked.withLock { $0 } == [5])
        #expect(store.week?.nights[0].note == nil)
    }

    @Test func anUndoOfANoteThatChangedGetsItsOwnWords() async {
        var client = WeekClient.fake()
        let existing = week(note: "Someone else's words")
        client.week = { _, _ in existing }
        client.undoNote = { _ in throw PostgrestError(code: "FD012", message: "changed") }
        let store = WeekStore(householdID: UUID(), client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        #expect(await !store.undoNote(noteChange(5, night: id)))
        #expect(store.errorMessage == "That note has changed since. Here's the latest.")
        #expect(store.week?.nights[0].note == "Someone else's words")
    }
}
