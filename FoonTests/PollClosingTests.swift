import Foundation
import Testing
@testable import Foon

struct PollClosingTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func minutes(_ count: Double) -> Date { now.addingTimeInterval(count * 60) }

    // MARK: - Bounds

    @Test func theEarliestIsTenMinutesOutWithACushionRoundedUpToTheMinute() {
        let earliest = PollClosing.earliest(now: now)
        #expect(earliest >= now.addingTimeInterval(PollClosing.minimumLead))
        #expect(earliest.timeIntervalSince(now) <= PollClosing.minimumLead + 90)
        #expect(earliest.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) == 0)
    }

    @Test func theLatestIsDinnerTime() {
        #expect(PollClosing.latest(now: now, dinner: minutes(240)) == minutes(240))
    }

    @Test func dinnerTooCloseOrGoneStillLeavesTheMinimumToVoteIn() {
        let earliest = PollClosing.earliest(now: now)
        #expect(PollClosing.latest(now: now, dinner: minutes(3)) == earliest)
        #expect(PollClosing.latest(now: now, dinner: minutes(-60)) == earliest)
    }

    // MARK: - What's offered

    /// What goes to the server with dinner gone is a little past its floor (now + 10 minutes); the server caps that to the floor
    /// instead of refusing it, and is never asked for less than the floor.
    @Test func withDinnerGoneTheClientAsksForTheFloorPlusItsCushion() {
        guard case .at(let asked) = PollClosing.settled(.minutes(30), now: now, dinner: minutes(-60)) else { Issue.record("expected a time"); return }
        let overFloor = asked.timeIntervalSince(now) - PollClosing.minimumLead
        #expect(overFloor >= 0 && overFloor <= 90)
    }

    @Test func presetsThatFitBeforeDinnerAreOffered() {
        #expect(PollClosing.presets(now: now, dinner: minutes(240)) == [30, 60, 120])
        #expect(PollClosing.presets(now: now, dinner: minutes(90)) == [30, 60])
        #expect(PollClosing.presets(now: now, dinner: minutes(30)) == [30])
        #expect(PollClosing.presets(now: now, dinner: minutes(20)).isEmpty)
    }

    @Test func todaysThirtyMinutesIsTheDefaultWhenItFits() {
        #expect(PollClosing.defaultChoice(now: now, dinner: minutes(240)) == .minutes(30))
        #expect(PollClosing.defaultChoice(now: now, dinner: minutes(30)) == .minutes(30))
    }

    @Test func withDinnerSoonerTheDefaultIsDinner() {
        #expect(PollClosing.defaultChoice(now: now, dinner: minutes(20)) == .at(minutes(20)))
        #expect(PollClosing.defaultChoice(now: now, dinner: minutes(3)) == .at(PollClosing.earliest(now: now)))
    }

    // MARK: - Settling what was picked, at Start

    @Test func aPresetThatStillFitsStaysAPreset() {
        #expect(PollClosing.settled(.minutes(60), now: now, dinner: minutes(240)) == .minutes(60))
    }

    @Test func aPresetThatDinnerHasOvertakenBecomesDinner() {
        #expect(PollClosing.settled(.minutes(120), now: now, dinner: minutes(100)) == .at(minutes(100)))
    }

    @Test func aTimeInsideTheBoundsIsKept() {
        #expect(PollClosing.settled(.at(minutes(45)), now: now, dinner: minutes(240)) == .at(minutes(45)))
    }

    @Test func aTimeTooSoonOrTooLateIsPulledIn() {
        let earliest = PollClosing.earliest(now: now)
        #expect(PollClosing.settled(.at(minutes(2)), now: now, dinner: minutes(240)) == .at(earliest))
        #expect(PollClosing.settled(.at(minutes(300)), now: now, dinner: minutes(240)) == .at(minutes(240)))
    }

    @Test func closingTimeIsNowPlusMinutesOrTheChosenTime() {
        #expect(PollClosing.closes(.minutes(30), now: now) == minutes(30))
        #expect(PollClosing.closes(.at(minutes(45)), now: now) == minutes(45))
    }

    // MARK: - What the server is sent

    @Test func aPresetSendsMinutesOnly() throws {
        let json = try encoded(PollClient.StartParams(night: UUID(), closing: .minutes(30), choices: []))
        #expect(json["minutes"] as? Int == 30)
        #expect(json["close_at"] == nil)
    }

    @Test func aTimeSendsTheMomentOnly() throws {
        let json = try encoded(PollClient.StartParams(night: UUID(), closing: .at(Date(timeIntervalSince1970: 1_800_000_000)), choices: []))
        #expect(json["minutes"] == nil)
        #expect(json["close_at"] as? String == "2027-01-15T08:00:00Z")
    }

    private func encoded(_ params: PollClient.StartParams) throws -> [String: Any] {
        let data = try JSONEncoder().encode(params)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
