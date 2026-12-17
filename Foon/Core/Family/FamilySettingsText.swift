import Foundation

/// Text the Family settings screens build from what they already hold (Quiet Kitchen group 09). Pure, so it's tested.
enum FamilySettingsText {
    /// Food rules' allergy section: one line per person with allergies, in the order the library holds them.
    static func allergyLines(_ allergies: [MemberAllergies]) -> [String] {
        allergies.filter(\.hasAllergies).map { person in
            let names = person.displayNames.formatted(.list(type: .and))
            return String(localized: "\(person.firstName): \(names)",
                          comment: "Food rules: a person's allergies, as in Nora: Milk and Eggs")
        }
    }

    /// What Food rules says under the allergies. While they're first being read it says so, so the section is never
    /// empty in a way that reads as nobody having any.
    static func allergyNote(_ allergies: [MemberAllergies], lookup: LibraryLookup) -> String? {
        if lookup == .unread { return AllergyMatcher.offlineNote }
        if lookup.isOutOfDate { return AllergyMatcher.outOfDateNote }
        guard lookup == .loaded else { return String(localized: "Checking allergies…") }
        return allergyLines(allergies).isEmpty
            ? String(localized: "Nobody in the family has allergies on file.")
            : nil
    }
}

/// One month of dinner memories, newest first, under its own heading.
struct MemoryMonth: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let dinners: [MemoryDinner]
}

extension DinnerMemories {
    /// Groups the timeline by month as it comes, newest first: "December", with the year when it isn't this one.
    static func months(_ dinners: [MemoryDinner], today: CalendarDay, calendar: Calendar,
                       locale: Locale = .current) -> [MemoryMonth] {
        var months: [MemoryMonth] = []
        for dinner in dinners {
            let day = dinner.night.date
            let id = "\(day.year)-\(day.month)"
            if let last = months.last, last.id == id {
                months[months.count - 1] = MemoryMonth(id: id, title: last.title, dinners: last.dinners + [dinner])
            } else {
                var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.wide)
                if day.year != today.year { style = style.year() }
                style.locale = locale
                months.append(MemoryMonth(id: id, title: day.date(in: calendar).formatted(style), dinners: [dinner]))
            }
        }
        return months
    }
}
