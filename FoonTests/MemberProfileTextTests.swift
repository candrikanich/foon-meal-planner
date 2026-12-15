import Foundation
import Testing
@testable import Foon

/// The Family person screens' new lines (#391): the profile subtitle and the allergy editor's summary.
struct MemberProfileTextTests {
    @Test func subtitleIsAgeThenFamilyRole() {
        #expect(Member.fixture(ageGroup: .kid).profileSubtitle == "Kid")
        #expect(Member.fixture(ageGroup: .adult, guardian: true, role: .planner).profileSubtitle == "Adult · Parent")
        #expect(Member.fixture(ageGroup: .adult, role: .planner).profileSubtitle == "Adult")
    }

    @Test func summaryNamesWhatGetsFlagged() {
        let answer = OnboardingModel.Answer(allergens: [.eggs, .milk], otherText: "kiwi, ")
        #expect(answer.flaggedSummary(for: "Nora") == "Dishes with milk, eggs, or kiwi get flagged for Nora.")
        #expect(OnboardingModel.Answer(allergens: [.milk]).flaggedSummary(for: nil)
            == "Dishes with milk get flagged for you.")
    }

    @Test func nothingChosenSaysNothing() {
        #expect(OnboardingModel.Answer().flaggedSummary(for: "Nora") == nil)
        #expect(OnboardingModel.Answer(allergens: [.custom], otherText: " , ").flaggedSummary(for: "Nora") == nil)
    }
}
