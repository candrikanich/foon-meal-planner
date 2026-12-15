import Foundation

/// Keep on hand's card (docs/spec.md → Keep-on-hand list): which staples need buying. Out says only "out", since its quick
/// line can be removed while it stays out; low goes on the next weekly list. Nothing to add by hand, so the card only says so.
struct StapleSummary: Equatable {
    let title: String
    let details: [String]

    /// Names in the order the screen lists them. Nil when everything's in.
    init?(low: [String], out: [String]) {
        let count = low.count + out.count
        guard count > 0 else { return nil }
        title = count == 1 ? String(localized: "1 staple to restock")
                           : String(localized: "\(count) staples to restock", comment: "Keep on hand: low and out staples")
        details = [
            out.isEmpty ? nil : String(localized: "Out: \(out.formatted(.list(type: .and)))",
                                       comment: "Keep on hand: staples that are out"),
            low.isEmpty ? nil : String(localized: "On the next weekly list: \(low.formatted(.list(type: .and)))",
                                       comment: "Keep on hand: staples running low")
        ].compactMap { $0 }
    }
}
