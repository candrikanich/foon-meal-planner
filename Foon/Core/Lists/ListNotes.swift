import Foundation

/// The note on a list line when two things have something to say about it. Mirrors `merge_line_notes`: an allergy note can't be
/// lost to whatever the line already said, so both stay, newest first and never repeated. Past the database's limit the oldest
/// text is cut, visibly.
enum ListNotes {
    static let limit = 400

    static func merged(existing: String?, incoming: String?) -> String? {
        guard let incoming, !incoming.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return existing }
        guard let existing else { return incoming }
        if existing.contains(incoming) { return existing }
        let joined = incoming + "; " + existing
        guard joined.unicodeScalars.count > limit else { return joined }
        var cut = String.UnicodeScalarView(joined.unicodeScalars.prefix(limit - 1))
        cut.append("…")
        return String(cut)
    }

    /// What a shopper can tell the family after "Couldn't find it" (#405). Short enough to read at a glance, and well inside
    /// `limit` so it never pushes an allergy note out of the merged line.
    static let familyNoteLimit = 120

    /// What the shopper typed, as one line of at most `familyNoteLimit` characters; nil when there's nothing to say.
    static func familyNote(_ typed: String) -> String? {
        let oneLine = typed.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return oneLine.isEmpty ? nil : String(oneLine.prefix(familyNoteLimit))
    }

    /// The note to put on the line, or nil: nothing typed, or no room without cutting the oldest text, which is where an
    /// allergy note sits. The family is told either way (#405).
    static func noteToAdd(_ typed: String, after existing: String?) -> String? {
        familyNote(typed).flatMap { fits($0, after: existing) ? $0 : nil }
    }

    /// Whether `note` can join what the line already says without `merged` cutting anything. It cuts the oldest text, which is
    /// where an allergy note sits, so a family note that wouldn't fit is not added (#405).
    static func fits(_ note: String, after existing: String?) -> Bool {
        guard let existing, !existing.contains(note) else { return true }
        return (note + "; " + existing).unicodeScalars.count <= limit
    }

    /// Whether a line with this note already says what `note` would add.
    static func covers(_ existing: String?, _ note: String?) -> Bool {
        guard let note else { return true }
        return existing?.contains(note) == true
    }
}
