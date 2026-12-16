import Foundation
import Testing
@testable import Foon

/// A freezer night's reminder to move dinner to the fridge (#408): the evening before, to the cook or else the planners,
/// inside the preset and the week's budget, and off when this person turns it off.
@Suite struct FreezerThawReminderTests {
    private typealias F = PlannerFixture
    private let item = UUID()

    private func freezerNight(_ day: Int, cook: UUID? = nil, home: [Member] = F.family, out: [Member] = []) -> ReminderNight {
        var night = F.night(day, home: home, out: out)
        night.stashItemID = item
        night.cookID = cook
        return night
    }

    private func onlyThaws(_ reminders: [PlannedReminder]) -> [PlannedReminder] {
        reminders.filter { $0.id.contains(".thaw.") }
    }

    private func plan(_ nights: [ReminderNight], me: Member = F.ann, members: [Member] = F.family,
                      settings: HouseholdSettings = F.settings, thaws: Bool = true,
                      history: [ReminderHistory] = [], now: Date = F.at(8, 10)) -> [PlannedReminder] {
        var inputs = F.inputs(me: me, members: members, settings: settings, weeks: [F.week(nights)], history: history, now: now)
        inputs.thawsFreezerNights = thaws
        return onlyThaws(NotificationPlanner.plan(inputs))
    }

    @Test func aPlannerIsToldTheEveningBefore() throws {
        let night = freezerNight(11)
        let reminder = try #require(plan([night]).first)
        #expect(reminder.fireAt == F.at(10, 19, 30))
        #expect(reminder.kind == .prep, "it's a prep reminder, so the presets and the budget already cover it")
        #expect(reminder.nightID == night.id)
        #expect(reminder.route == .night(night.id, F.day(11)))
        #expect(reminder.dinnerAt == F.at(11, 18))
    }

    @Test func itsWordsAreOursAndNameNoDish() throws {
        let reminder = try #require(plan([freezerNight(11)]).first)
        #expect(reminder.title == "Dinner tomorrow")
        #expect(reminder.body == ReminderText.thawFromFreezerBody)
        #expect(reminder.body == "Move dinner from the freezer to the fridge to thaw.")
    }

    @Test func theCookIsToldAndThePlannersAreNot() throws {
        let night = freezerNight(11, cook: F.ben.id)
        #expect(plan([night], me: F.ben).count == 1)
        #expect(plan([night], me: F.ann).isEmpty, "someone's cooking, so it's theirs")
    }

    @Test func withNobodyCookingThePlannersHomeAreTold() {
        let night = freezerNight(11)
        #expect(plan([night], me: F.ann).count == 1)
        #expect(plan([night], me: F.ben).isEmpty)
        #expect(plan([night], me: F.kim).isEmpty)
    }

    @Test func aCookWhoCantBeToldLeavesItToThePlanners() {
        let out = freezerNight(11, cook: F.ben.id, out: [F.ben])
        #expect(plan([out], me: F.ann).count == 1, "the cook's out that night, so the claim is on hold")
        let noPhone = Member.fixture(firstName: "Sam", guardian: true)
        let night = freezerNight(11, cook: noPhone.id, home: F.family + [noPhone])
        #expect(plan([night], me: F.ann, members: F.family + [noPhone]).count == 1, "a profile with no account has no phone")
        let gone = Member.fixture(firstName: "Pat", guardian: true, status: .removed, userID: UUID())
        let left = freezerNight(11, cook: gone.id)
        #expect(plan([left], me: F.ann, members: F.family + [gone]).count == 1)
    }

    @Test func anOrdinaryNightWithoutAFreezerItemHasNone() {
        #expect(plan([F.night(11)]).isEmpty)
    }

    @Test func leftoversAndQuickPicksHaveNone() {
        var takeout = freezerNight(11)
        takeout.quickPick = .takeout
        #expect(plan([takeout]).isEmpty)
        var empty = freezerNight(11)
        empty.mealID = nil
        #expect(plan([empty]).isEmpty)
    }

    @Test func anUnapprovedWeekAnAwayNightAndAnEmptyHouseAskNobody() {
        var inputs = F.inputs(weeks: [F.week([freezerNight(11)], approved: false)])
        inputs.thawsFreezerNights = true
        #expect(onlyThaws(NotificationPlanner.plan(inputs)).isEmpty)
        var away = F.settings
        away.awayDates = [AwayDates(from: F.day(11), to: F.day(11))]
        #expect(plan([freezerNight(11)], settings: away).isEmpty)
        #expect(plan([freezerNight(11, home: [])]).isEmpty)
    }

    @Test func turningItOffStopsIt() {
        #expect(plan([freezerNight(11)], thaws: false).isEmpty)
    }

    @Test func turningItOffLeavesPrepStepsAlone() {
        var withStep = F.night(11, steps: [F.thaw])
        withStep.attendance = Dictionary(uniqueKeysWithValues: F.family.map { ($0.id, true) })
        var inputs = F.inputs(weeks: [F.week([withStep])])
        inputs.thawsFreezerNights = false
        #expect(NotificationPlanner.plan(inputs).contains { $0.kind == .prep })
    }

    @Test func aNightAlreadyPastTheEveningBeforeGetsNoLateReminder() {
        #expect(plan([freezerNight(11)], now: F.at(10, 20)).isEmpty, "7:30pm has gone by")
        #expect(plan([freezerNight(11)], now: F.at(10, 19)).count == 1)
    }

    @Test func oneAlreadySentIsntSentAgain() throws {
        let night = freezerNight(11)
        let id = try #require(plan([night]).first?.id)
        #expect(plan([night], history: [ReminderHistory(id: id, sentAt: F.at(10, 19, 30))], now: F.at(10, 19, 45)).isEmpty)
    }

    @Test func movingTheNightMovesTheReminder() throws {
        var night = freezerNight(11)
        let before = try #require(plan([night]).first)
        night = ReminderNight(id: night.id, date: F.day(12), mealID: night.mealID, stashItemID: night.stashItemID,
                              attendance: night.attendance)
        let after = try #require(plan([night]).first)
        #expect(after.id == before.id, "the same reminder, so the phone replaces it rather than adding another")
        #expect(after.fireAt == F.at(11, 19, 30))
    }

    @Test func swappingTheNightOrItsItemCancelsOrChangesIt() throws {
        let night = freezerNight(11)
        let first = try #require(plan([night]).first)
        var swapped = night
        swapped.stashItemID = nil
        #expect(plan([swapped]).isEmpty, "a swapped night has no freezer item, so nothing is planned")
        var another = night
        another.stashItemID = UUID()
        let second = try #require(plan([another]).first)
        #expect(second.id != first.id, "a different item is a different reminder")
    }

    @Test func itSitsInsideQuietHours() throws {
        var settings = F.settings
        settings.dinnerTime = "20:00"
        let reminder = try #require(plan([freezerNight(11)], settings: settings).first)
        #expect(reminder.fireAt == F.at(10, 19, 30), "7:30pm is before quiet hours begin")
    }

    @Test func itCountsAgainstTheWeeksBudget() {
        var settings = F.settings
        settings.notificationPreset = .light
        let sent = (0..<8).map { ReminderHistory(id: "foon.reminder.other\($0)", sentAt: F.at(8, 9)) }
        #expect(plan([freezerNight(11)], settings: settings, history: sent).isEmpty, "Light's 8 for the week are used")
        #expect(plan([freezerNight(11)], settings: settings, history: Array(sent.prefix(7))).count == 1)
    }

    @Test func lightStillGetsIt() {
        var settings = F.settings
        settings.notificationPreset = .light
        #expect(plan([freezerNight(11)], settings: settings).count == 1, "every preset sends prep reminders")
    }

    @Test func aFollowUpGoesOnEngagedOnly() {
        var engaged = F.settings
        engaged.notificationPreset = .engaged
        #expect(plan([freezerNight(11)], settings: engaged).count == 2)
        #expect(plan([freezerNight(11)]).count == 1)
    }
}

@Suite struct FreezerThawWordsTests {
    @Test func theIdentifierNamesThePersonTheNightAndTheItem() {
        let me = UUID(), night = UUID(), item = UUID()
        let id = ReminderID.thaw(me: me, night: night, item: item)
        #expect(ReminderID.isReminder(id))
        #expect(id.contains(me.uuidString) && id.contains(night.uuidString) && id.contains(item.uuidString))
    }

    @Test func aSnapshotCachedBeforeCooksExistedStillReads() throws {
        let night = ReminderNight(id: UUID(), date: PlannerFixture.day(11), mealID: UUID(), stashItemID: UUID())
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(night)) as? [String: Any])
        object["cookID"] = nil
        let decoded = try JSONDecoder().decode(ReminderNight.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.cookID == nil)
        #expect(decoded.stashItemID == night.stashItemID)
    }
}
