import Foundation
import Supabase
import Synchronization
import Testing
@testable import Foon

private let sunday = CalendarDay(year: 2037, month: 11, day: 1)
private let family: [Member] = (0..<4).map { .fixture(firstName: "Person \($0)", userID: UUID()) }
private let both = DinnerJobSettings(jobs: [.setTable, .dishes])

private func week(from start: CalendarDay = sunday, picks: [Int: [DinnerJob: UUID]] = [:], home: Set<UUID>? = nil) -> [WeekNight] {
    let here = home ?? Set(family.map(\.id))
    return (0..<7).map { index in
        WeekNight(id: UUID(), date: start.adding(days: index), effort: .normal, dinnerTime: nil, mealID: UUID(), mealName: "Chili",
                  quickPick: nil, locked: false, attendance: Dictionary(uniqueKeysWithValues: family.map { ($0.id, here.contains($0.id)) }),
                  jobPicks: picks[index] ?? [:])
    }
}

private func forWeek(_ nights: [WeekNight], _ settings: DinnerJobSettings = both, members: [Member] = family) -> [UUID: [DinnerJobs.Assignment]] {
    DinnerJobs.forWeek(nights: nights, settings: settings, members: members, claims: [], away: [], today: sunday)
}

struct DinnerJobPicksTests {
    @Test func aPickChangesOnlyItsNightAndJob() {
        let plainWeek = week()
        let before = forWeek(plainWeek)
        let target = plainWeek[2]
        let picked = family.first { person in before[target.id]?.first { $0.job == .dishes }?.memberID != person.id }!
        var nights = plainWeek
        nights[2].jobPicks = [.dishes: picked.id]
        let after = forWeek(nights)

        #expect(after[target.id]?.first { $0.job == .dishes }?.memberID == picked.id)
        #expect(after[target.id]?.first { $0.job == .dishes }?.byHand == true)
        #expect(after[target.id]?.first { $0.job == .setTable } == before[target.id]?.first { $0.job == .setTable },
                "the other job that night is the rotation's")
        for night in plainWeek where night.id != target.id {
            #expect(after[night.id] == before[night.id], "every other night comes out as it would have: the rotation carries on")
        }
    }

    @Test func aPickDoesNotShiftWhoseTurnIsNext() {
        let nights = week()
        let rotation = forWeek(nights)
        var picked = nights
        picked[0].jobPicks = [.dishes: family[0].id, .setTable: family[0].id]
        let later = forWeek(picked)
        for night in nights.dropFirst() { #expect(later[night.id] == rotation[night.id]) }
    }

    @Test func aPickThatNoLongerFitsIsLeftOutAndComesBack() {
        let gone = Member.fixture(firstName: "Gone", status: .removed, userID: UUID())
        var nights = week(picks: [1: [.dishes: gone.id]])
        #expect(forWeek(nights, members: family + [gone])[nights[1].id]?.contains { $0.byHand } == false, "a removed person is skipped")
        nights[1].jobPicks = [.clearTable: family[0].id]
        #expect(forWeek(nights)[nights[1].id]?.contains { $0.byHand } == false, "so is a job that's off")
        nights[1].jobPicks = [.dishes: family[0].id]
        #expect(forWeek(nights, DinnerJobSettings())[nights[1].id] == nil, "and with no jobs on, nothing shows")
        #expect(forWeek(nights)[nights[1].id]?.first { $0.job == .dishes }?.byHand == true, "back on, it's there again")
    }

    @Test func aNightWithNothingToSetTheTableForTakesNoPick() {
        var nights = week()
        nights[3] = WeekNight(id: nights[3].id, date: nights[3].date, effort: .normal, mealID: nil, quickPick: .eatOut, locked: false,
                              attendance: nights[3].attendance, jobPicks: [.dishes: family[0].id])
        #expect(forWeek(nights)[nights[3].id] == nil)
    }

    @Test func aPickCanGiveSomeoneTwoJobsBecauseAPlannerChoseIt() {
        let nights = week(picks: [4: [.setTable: family[1].id, .dishes: family[1].id]])
        let jobs = forWeek(nights)[nights[4].id] ?? []
        #expect(jobs.map(\.memberID) == [family[1].id, family[1].id])
    }

    @Test func rowsNameTheJobAndWhetherItWasPickedByHand() {
        let nights = week(picks: [2: [.dishes: family[3].id]])
        let assigned = forWeek(nights)
        let rows = DinnerJobs.rows(for: nights[2], in: assigned, members: family, today: sunday)
        #expect(rows.map(\.job) == [.setTable, .dishes])
        #expect(rows.first { $0.job == .dishes }?.member.id == family[3].id)
        #expect(rows.first { $0.job == .dishes }?.byHand == true)
        #expect(rows.first { $0.job == .setTable }?.byHand == false)
        #expect(DinnerJobs.rows(for: nights[0], in: assigned, members: family, today: nights[1].date).isEmpty, "not for a night gone by")
    }

    @Test func candidatesAreWhoIsHomeAndEatsWithTheFamily() {
        var separate = Member.fixture(firstName: "Sep", userID: UUID())
        separate.eatsSeparately = true
        let members = family + [separate]
        let night = WeekNight(id: UUID(), date: sunday, effort: .normal, mealID: UUID(), locked: false,
                              attendance: [family[0].id: true, family[1].id: false, separate.id: true])
        #expect(DinnerJobs.candidates(for: night, members: members).map(\.id) == [family[0].id])
    }

    @Test func picksReadLeniently() {
        let id = UUID()
        #expect(DinnerJobs.picks(from: ["dishes": id.uuidString, "laundry": id.uuidString, "set_table": "nope"]) == [.dishes: id])
        #expect(DinnerJobs.picks(from: nil).isEmpty)
    }
}

struct DinnerRotationTests {
    private let weekly = DinnerJobSettings(jobs: [.setTable, .dishes], rotation: .week)

    @Test func eachNightIsTheDefaultAndABadValueReadsAsIt() throws {
        #expect(DinnerJobSettings().rotation == .night)
        let week = try JSONDecoder().decode(DinnerJobSettings.self, from: Data(#"{"jobs": ["dishes"], "rotation": "week"}"#.utf8))
        #expect(week.rotation == .week)
        let odd = try JSONDecoder().decode(DinnerJobSettings.self, from: Data(#"{"jobs": ["dishes"], "rotation": "fortnight"}"#.utf8))
        #expect(odd.rotation == .night)
        let none = try JSONDecoder().decode(DinnerJobSettings.self, from: Data(#"{"jobs": ["dishes"]}"#.utf8))
        #expect(none.rotation == .night)
    }

    @Test func eachWeekKeepsAJobWithOnePersonAllWeek() {
        let nights = week()
        let assigned = forWeek(nights, weekly)
        for job in [DinnerJob.setTable, .dishes] {
            let who = Set(nights.compactMap { assigned[$0.id]?.first { $0.job == job }?.memberID })
            #expect(who.count == 1, "\(job) stays with one person")
        }
        let owners = [DinnerJob.setTable, .dishes].compactMap { job in assigned[nights[0].id]?.first { $0.job == job }?.memberID }
        #expect(Set(owners).count == 2, "and the two jobs go to different people")
    }

    @Test func theNextWeekMovesOnToSomeoneElse() {
        let thisWeek = forWeek(week(), weekly)
        let nextStart = sunday.adding(days: 7)
        let next = week(from: nextStart)
        let nextWeek = forWeek(next, weekly)
        let dishesNow = thisWeek.values.first?.first { $0.job == .dishes }?.memberID
        let dishesThen = nextWeek[next[0].id]?.first { $0.job == .dishes }?.memberID
        #expect(dishesNow != nil && dishesThen != nil && dishesNow != dishesThen)
    }

    @Test func someoneWhoIsOutThatNightIsCoveredByWhoeverIsHome() {
        var nights = week()
        let owner = forWeek(nights, weekly)[nights[0].id]?.first { $0.job == .dishes }?.memberID
        nights[2].attendance[owner!] = false
        let assigned = forWeek(nights, weekly)
        let covered = assigned[nights[2].id]?.first { $0.job == .dishes }?.memberID
        #expect(covered != nil && covered != owner, "someone else does it that night")
        #expect(assigned[nights[3].id]?.first { $0.job == .dishes }?.memberID == owner, "and they're back on it the next")
    }

    @Test func theCookIsNeverGivenAJobEvenWhenItIsTheirWeek() {
        let nights = week()
        let owner = forWeek(nights, weekly)[nights[0].id]?.first { $0.job == .dishes }?.memberID
        let claim = NightClaim(nightID: nights[1].id, memberID: owner!, date: nights[1].date)
        let assigned = DinnerJobs.forWeek(nights: nights, settings: weekly, members: family, claims: [claim], away: [], today: sunday)
        #expect(assigned[nights[1].id]?.contains { $0.memberID == owner } == false)
    }

    @Test func aCoverNeverTakesAnotherJobsOwnerWhoIsHome() {
        let three = family.prefix(3).map(\.id)
        let nights = week(home: Set(three))
        let owners = forWeek(nights, weekly)[nights[0].id] ?? []
        let setTable = owners.first { $0.job == .setTable }!.memberID
        let dishes = owners.first { $0.job == .dishes }!.memberID
        let cover = three.first { $0 != setTable && $0 != dishes }!
        let claim = NightClaim(nightID: nights[1].id, memberID: setTable, date: nights[1].date)
        let assigned = DinnerJobs.forWeek(nights: nights, settings: weekly, members: Array(family.prefix(3)), claims: [claim],
                                          away: [], today: sunday)
        let cooked = assigned[nights[1].id] ?? []
        #expect(cooked.first { $0.job == .dishes }?.memberID == dishes, "the dishes stay with their owner")
        #expect(cooked.first { $0.job == .setTable }?.memberID == cover, "and the one who's free covers")
    }

    @Test func eachNightStillRotates() {
        let assigned = forWeek(week())
        let who = Set(assigned.values.compactMap { $0.first { $0.job == .dishes }?.memberID })
        #expect(who.count > 1)
    }
}

private let ann = Member.fixture(firstName: "Ann", role: .planner)
private let ben = Member.fixture(firstName: "Ben")
private let gmt: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private func jobChange(_ id: Int64 = 1, kind: PlanChange.Kind = .job, night: UUID = UUID(), before: [DinnerJob: UUID] = [:],
                       after: [DinnerJob: UUID]) -> PlanChange {
    PlanChange(id: id, nightID: night, nightDate: sunday.adding(days: 2), actorID: ann.id, kind: kind,
               beforeJobPicks: before, afterJobPicks: after, afterLocked: false, restorable: false,
               createdAt: Date(timeIntervalSince1970: 2_000_000_000))
}

struct DinnerJobChangeTests {
    private func line(_ change: PlanChange) -> String {
        PlanChangeText.line(change, members: [ann, ben], today: sunday, calendar: gmt)
    }

    @Test func theLogSaysWhoHadTheJobHandedToThem() {
        #expect(line(jobChange(after: [.dishes: ben.id])) == "Ann gave Do the dishes on Tuesday to Ben")
        #expect(line(jobChange(before: [.dishes: ben.id], after: [:])) == "Ann put Do the dishes on Tuesday back in the rotation")
        #expect(line(jobChange(kind: .jobUndo, after: [:])) == "Ann undid a dinner job change on Tuesday")
    }

    @Test func aRemovedPersonIsNamedLikeEverywhereElse() {
        let gone = Member.fixture(firstName: "Ben", status: .removed)
        let text = PlanChangeText.line(jobChange(after: [.dishes: gone.id]), members: [ann, gone], today: sunday, calendar: gmt)
        #expect(text.hasSuffix("to Former member"))
    }

    @Test func aJobChangeIsNotTheNightMovingSoAPicksUndoLooksPastIt() {
        let swap = PlanChange(id: 1, nightID: UUID(), nightDate: sunday, actorID: ann.id, kind: .pick, afterLocked: false,
                              restorable: true, createdAt: .now)
        let job = jobChange(2, after: [.dishes: ben.id])
        #expect(PlanActivity.newestPickChange(in: [job, swap])?.id == 1)
    }

    @Test func undoIsOfferedOnlyForTheNewestJobChangeWhileTheNightHoldsIt() {
        var night = WeekNight(id: UUID(), date: sunday.adding(days: 2), effort: .normal, locked: false, attendance: [:],
                              jobPicks: [.dishes: ben.id])
        let first = jobChange(1, after: [.dishes: ben.id])
        let second = jobChange(2, before: [.dishes: ben.id], after: [.dishes: ann.id])
        #expect(PlanActivity.canUndoJob([first], on: night, today: sunday)?.id == 1)
        #expect(PlanActivity.canUndoJob([second, first], on: night, today: sunday) == nil, "the night doesn't hold the newest one")
        night.jobPicks = [.dishes: ann.id]
        #expect(PlanActivity.canUndoJob([second, first], on: night, today: sunday)?.id == 2)
        #expect(PlanActivity.canUndoJob([jobChange(3, kind: .jobUndo, after: [.dishes: ann.id]), second], on: night, today: sunday) == nil,
                "an undo isn't undone")
        #expect(PlanActivity.canUndoJob([second], on: night, today: night.date.adding(days: 1)) == nil, "not once the night's over")
    }

    @Test func titlesSayWhereUndoGoes() {
        #expect(PlanChangeText.undoJobTitle(jobChange(after: [.dishes: ben.id])) == "Undo: back to the rotation")
        #expect(PlanChangeText.undoJobTitle(jobChange(before: [.dishes: ben.id], after: [:])) == "Undo: back to the earlier jobs")
    }

    @Test func aLogRowDecodesItsPicksAndIgnoresJobsFromANewerApp() throws {
        let json = """
        {"id": 7, "night_id": "\(UUID().uuidString)", "actor_member_id": null, "kind": "job", "linked_date": null,
         "before_meal_id": null, "before_quick_pick": null, "after_meal_id": null, "after_quick_pick": null,
         "before_note": null, "after_note": null, "before_job_picks": {},
         "after_job_picks": {"dishes": "\(ben.id.uuidString)", "mop": "\(ann.id.uuidString)"},
         "after_locked": false, "restorable": false, "created_at": "2037-11-03T10:00:00Z", "plan_nights": {"date": "2037-11-03"},
         "before_meal": null, "after_meal": null}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let change = try decoder.decode(PlanChange.self, from: Data(json.utf8))
        #expect(change.kind == .job)
        #expect(change.afterJobPicks == [.dishes: ben.id])
        #expect(change.beforeJobPicks.isEmpty)
    }
}

@MainActor
struct DinnerJobPickStoreTests {
    private func store(client: WeekClient, nights: [WeekNight]) async -> WeekStore {
        var client = client
        let existing = Week(planID: UUID(), start: sunday, nights: nights)
        client.week = { _, _ in existing }
        let store = WeekStore(householdID: UUID(), client: client, today: { sunday })
        await store.load(settings: HouseholdSettings())
        return store
    }

    @Test func aPickShowsAtOnceAndIsSentToTheServer() async {
        let nights = week()
        let sent = Mutex<[(UUID, DinnerJob, UUID?)]>([])
        var client = WeekClient.fake()
        client.setJobPick = { night, job, member in sent.withLock { $0.append((night, job, member)) } }
        let store = await store(client: client, nights: nights)
        #expect(await store.setJobPick(.dishes, to: ben.id, nightID: nights[2].id))
        #expect(store.week?.nights[2].jobPicks == [.dishes: ben.id])
        #expect(sent.withLock { $0.map(\.1) } == [.dishes])
        #expect(sent.withLock { $0.first?.2 } == ben.id)
        #expect(await store.setJobPick(.dishes, to: nil, nightID: nights[2].id))
        #expect(store.week?.nights[2].jobPicks.isEmpty == true, "back to the rotation")
        #expect(sent.withLock { $0.count } == 2)
    }

    @Test func aRefusedPickReadsTheWeekBackAndSaysWhy() async {
        let nights = week()
        var client = WeekClient.fake()
        client.setJobPick = { _, _, _ in throw PostgrestError(code: "FD030", message: "that night is over") }
        let store = await store(client: client, nights: nights)
        #expect(await store.setJobPick(.dishes, to: ben.id, nightID: nights[0].id) == false)
        #expect(store.week?.nights[0].jobPicks.isEmpty == true, "the server's week is back")
        #expect(store.errorMessage == "That night's over, so its jobs can't change.")
    }

    @Test func undoSendsTheChange() async {
        let nights = week()
        let sent = Mutex<[Int64]>([])
        var client = WeekClient.fake()
        client.undoJobPick = { id in sent.withLock { $0.append(id) } }
        let store = await store(client: client, nights: nights)
        #expect(await store.undoJobPick(jobChange(9, night: nights[1].id, after: [.dishes: ben.id])))
        #expect(sent.withLock { $0 } == [9])
    }
}
