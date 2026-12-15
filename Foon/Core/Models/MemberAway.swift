import Foundation

/// A stretch one person is away (`member_away_dates`), both nights included (docs/spec.md → Away dates, #404). It puts them out
/// of those nights the way a usual schedule does: the server writes it onto attendance, so the day card, the check-in, allergy
/// checks, Build my week and the dislike rule all follow. A night someone already answered by hand keeps the answer.
struct MemberAway: Decodable, Hashable, Identifiable, Sendable {
    let id: UUID
    let memberID: UUID
    let nights: AwayDates

    init(id: UUID, memberID: UUID, nights: AwayDates) {
        self.id = id
        self.memberID = memberID
        self.nights = nights
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case memberID = "member_id"
        case first = "first_night"
        case last = "last_night"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        memberID = try container.decode(UUID.self, forKey: .memberID)
        let first = try container.decode(CalendarDay.self, forKey: .first)
        let last = try container.decode(CalendarDay.self, forKey: .last)
        guard first <= last else {
            throw DecodingError.dataCorruptedError(forKey: .last, in: container, debugDescription: "Ends before it starts")
        }
        nights = AwayDates(from: first, to: last)
    }
}

extension MemberAway {
    /// The server's `may_set_member_away`: a planner can for anyone still in the family, an adult for themselves, and a parent
    /// for their kids. Nobody can for someone who was removed.
    static func mayEdit(_ member: Member, me: Member?, isPlanner: Bool, isParent: Bool) -> Bool {
        guard member.status != .removed else { return false }
        if isPlanner { return true }
        switch member.ageGroup {
        case .adult: return me?.id == member.id
        case .kid: return isParent
        }
    }

    /// What's still ahead, for people still in the family: ended stretches have nothing left to show, and a removed person's
    /// are kept on the server but no longer apply. By first night, then name.
    static func upcoming(_ all: [MemberAway], members: [Member], today: CalendarDay) -> [(away: MemberAway, member: Member)] {
        let byID = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return all
            .compactMap { away -> (away: MemberAway, member: Member)? in
                guard away.nights.to >= today, let member = byID[away.memberID], member.status != .removed else { return nil }
                return (away, member)
            }
            .sorted { ($0.away.nights.from, $0.member.firstName) < ($1.away.nights.from, $1.member.firstName) }
    }

    /// "Nora, Dec 20 to Dec 27".
    func summary(for member: Member, today: CalendarDay) -> String {
        String(localized: "\(member.firstName), \(nights.summary(today: today))", comment: "A person's away dates: name, then short dates")
    }

    /// What marking these nights does, as the confirmation says it: who's left off, and that nothing planned is touched.
    static func confirmation(_ nights: AwayDates, for member: Member, today: CalendarDay) -> String {
        let count = nights.to.days(since: nights.from) + 1
        let length = count == 1 ? String(localized: "1 night.") : String(localized: "\(count) nights.")
        let out = String(localized: "\(member.firstName) is left off who's home, so dishes aren't picked around them, their allergies aren't checked, and they aren't asked if they'll be home. Dinners stay planned.")
        let hand = String(localized: "A night someone has already answered by hand keeps that answer.")
        return [length, out, hand].joined(separator: " ")
    }
}
