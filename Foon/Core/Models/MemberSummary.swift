import Foundation

extension MemberDraft {
    /// Once their return date has come they're home, so that's what the editor starts from, by the household's day.
    /// Away with no date stays away until someone says otherwise.
    func settlingReturn(today: CalendarDay) -> MemberDraft {
        guard status == .away, let awayUntil, awayUntil <= today else { return self }
        var settled = self
        settled.status = .active
        settled.awayUntil = nil
        return settled
    }
}

/// How a member reads on Family and on their profile.
extension Member {
    /// Their return date is their first night home (`member_usually_home`), so from that day on they're home, whether or
    /// not anyone has changed the status. `today` is the household's day.
    func isAway(today: CalendarDay) -> Bool {
        guard status == .away else { return false }
        return awayUntil.map { $0 > today } ?? true
    }

    var ageTitle: String {
        ageGroup == .adult ? String(localized: "Adult") : String(localized: "Kid")
    }

    var roleTitle: String {
        role == .planner ? String(localized: "Planner") : String(localized: "Member")
    }

    /// The profile's line under the name, from the round 4 frame: "Kid", or "Adult · Parent". Planning has its own row.
    var profileSubtitle: String {
        guardian ? String(localized: "\(ageTitle) · Parent", comment: "Profile subtitle: Adult, then the family role")
                 : ageTitle
    }

    func statusTitle(today: CalendarDay) -> String {
        guard isAway(today: today) else { return String(localized: "Home") }
        guard let day = awayUntil else { return String(localized: "Away") }
        let date = day.date().formatted(.dateTime.month(.abbreviated).day())
        return String(localized: "Away until \(date)", comment: "Member status: a short date such as Nov 4")
    }

    /// "Home every night", or the nights they're usually out.
    var scheduleTitle: String {
        let out = WeekMath.weekdays.filter { usuallyAway.contains($0.iso) }
        if out.isEmpty { return String(localized: "Home every night", comment: "A member's usual schedule") }
        if out.count == WeekMath.weekdays.count { return String(localized: "Out every night", comment: "A member's usual schedule") }
        let days = out.map { $0.shortName() }.joined(separator: ", ")
        return String(localized: "Out \(days)", comment: "A member's usual schedule: short weekday names")
    }
}

extension OnboardingModel.Answer {
    /// What the allergy editor's choices will do, as they're made: "Dishes with milk or eggs get flagged for Nora."
    /// `name` nil is the person's own profile. Nil with nothing chosen.
    func flaggedSummary(for name: String?) -> String? {
        let chosen = Allergen.allCases.filter { $0 != .custom && allergens.contains($0) }.map(\.displayName) + cleanedCustom
        guard !chosen.isEmpty else { return nil }
        let list = chosen.formatted(.list(type: .or))
        guard let name else {
            return String(localized: "Dishes with \(list) get flagged for you.", comment: "Allergy editor, own profile")
        }
        return String(localized: "Dishes with \(list) get flagged for \(name).",
                      comment: "Allergy editor: the allergens chosen, then the person's first name")
    }
}

extension MemberAllergies {
    /// The standard allergens in their usual order, then what a parent typed.
    var displayNames: [String] {
        Allergen.allCases.filter(allergens.contains).map(\.displayName.localizedCapitalized) + customTexts
    }
}
