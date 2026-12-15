import Foundation
import Testing
@testable import Foon

/// Quiet Kitchen group 08 (#395): Keep on hand's card and the receipt review's summary line.
struct ListsScreensTextTests {
    @Test func everythingInMeansNoCard() {
        #expect(StapleSummary(low: [], out: []) == nil)
    }

    @Test func theCardSaysWhereLowAndOutStaplesGo() {
        let summary = StapleSummary(low: ["Eggs", "Rice"], out: ["Black beans"])
        #expect(summary?.title == "3 staples to restock")
        #expect(summary?.details == ["Out: Black beans", "On the next weekly list: Eggs and Rice"])
        #expect(StapleSummary(low: ["Rice"], out: [])?.title == "1 staple to restock")
    }

    private func line(_ id: Int, _ item: UUID?) -> ReceiptMatcher.Line {
        ReceiptMatcher.Line(id: id, text: "LINE \(id)", key: "line \(id)",
                            match: item.map { ReceiptMatcher.Match(itemID: $0, confidence: 1, learned: false) })
    }

    @Test func theReviewSaysWhatConfirmMarksAndWhatsLeftToCheck() {
        let milk = UUID(), rice = UUID()
        var review = ReceiptReview([line(0, milk), line(1, rice), line(2, milk), line(3, nil)])
        #expect(review.summary == "2 items to mark bought · 1 line to check")
        review.assign(3, to: UUID())
        #expect(review.summary == "3 items to mark bought")
        review.setIncluded(0, false)
        review.setIncluded(2, false)
        #expect(review.summary == "2 items to mark bought")
        review.setIncluded(1, false)
        review.setIncluded(3, false)
        #expect(review.summary == "0 items to mark bought")
    }
}
