import Foundation

/// The short note anyone in the family can leave on a night ("Dinner at Grandma's", "Nora has practice till 6", #406).
/// It belongs to the night, not the dish: swapping or rebuilding the week leaves it where it is.
enum NightNote {
    /// The server enforces the same limit, counted in Unicode scalars the way Postgres counts characters.
    static let maxLength = 120

    /// What would be saved: the words with their edges trimmed, or nil when there are none (which removes the note).
    static func cleaned(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func length(_ text: String) -> Int { text.unicodeScalars.count }

    /// How many more characters fit; negative when the field is over.
    static func remaining(_ text: String) -> Int { maxLength - length(text) }

    /// The field's words cut to the limit, never through the middle of a character.
    static func clamped(_ text: String) -> String {
        var kept = ""
        var used = 0
        for character in text {
            let size = character.unicodeScalars.count
            guard used + size <= maxLength else { break }
            kept.append(character)
            used += size
        }
        return kept
    }

    /// A dinner that's over has nothing left to say, as on the server.
    static func canEdit(_ night: WeekNight, today: CalendarDay) -> Bool { night.date >= today }

    /// "Note: Dinner at Grandma's", for the card's VoiceOver summary.
    static func spoken(_ note: String) -> String {
        String(localized: "Note: \(note)", comment: "VoiceOver: a note the family left on a night, after the word Note")
    }
}
