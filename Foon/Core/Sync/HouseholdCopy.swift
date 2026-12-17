import Foundation
import SwiftData

// The household and who's in it, kept on the phone so Foon opens with no signal (#428). First names, emoji, roles, adult or
// kid, and status: what This Week needs to draw the family. Never allergies, consents, schedules or anything else about a
// person: those are read from the server each launch, and the allergy surfaces say they can't check until they are. The
// household's time zone and week start stay too, since they decide which week is this one.

@Model
final class CachedHousehold {
    @Attribute(.unique) var id: UUID
    /// Whose copy it is: a different account never opens another's.
    var userID: UUID
    var name: String
    var emoji: String?
    var ownerID: UUID?
    var timeZone: String?
    var weekStart: Int

    init(_ household: Household, userID: UUID) {
        id = household.id
        self.userID = userID
        name = household.name
        emoji = household.emoji
        ownerID = household.owner
        timeZone = household.planningSettings.timeZone
        weekStart = household.planningSettings.weekStart
    }
}

@Model
final class CachedMember {
    @Attribute(.unique) var id: UUID
    var householdID: UUID
    var firstName: String
    var avatar: String?
    var ageGroupRaw: String
    var guardian: Bool
    var roleRaw: String
    var statusRaw: String
    /// Which sign-in is theirs: it's how this phone knows who's using it, and so what they may do.
    var userID: UUID?
    /// Where the server listed them, so the family reads in the same order offline.
    var position: Int

    init(_ member: Member, position: Int) {
        self.position = position
        id = member.id
        householdID = member.householdID
        firstName = member.firstName
        avatar = member.avatar
        ageGroupRaw = member.ageGroup.rawValue
        guardian = member.guardian
        roleRaw = member.role.rawValue
        statusRaw = member.status.rawValue
        userID = member.userID
    }

    var member: Member {
        Member(id: id, householdID: householdID, firstName: firstName, avatar: avatar,
               ageGroup: AgeGroup(rawValue: ageGroupRaw) ?? .adult, guardian: guardian,
               role: MemberRole(rawValue: roleRaw) ?? .member, status: MemberStatus(rawValue: statusRaw) ?? .active,
               awayUntil: nil, userID: userID)
    }
}

/// Reads and writes the household copy. Each save replaces the last, so what the server changed or removed leaves the phone
/// at the next load; kid delete and consent withdrawal drop that member's row at once.
@MainActor
struct HouseholdCopy {
    let context: ModelContext

    func save(household: Household, members: [Member], for userID: UUID) {
        // A household still being set up has nothing to open yet, and a sample is made fresh.
        guard household.planningSettings.onboarded, !household.planningSettings.samplePending else { return }
        clear()
        context.insert(CachedHousehold(household, userID: userID))
        for (position, member) in members.enumerated() { context.insert(CachedMember(member, position: position)) }
        try? context.save()
    }

    func read(for userID: UUID) -> (household: Household, members: [Member])? {
        guard let cached = (try? context.fetch(FetchDescriptor<CachedHousehold>()))?.first(where: { $0.userID == userID }) else {
            return nil
        }
        var settings = HouseholdSettings()
        settings.timeZone = cached.timeZone
        settings.weekStart = cached.weekStart
        let household = Household(id: cached.id, name: cached.name, emoji: cached.emoji, owner: cached.ownerID, settings: settings)
        let members = ((try? context.fetch(FetchDescriptor<CachedMember>())) ?? [])
            .filter { $0.householdID == cached.id }.sorted { $0.position < $1.position }
        return (household, members.map(\.member))
    }

    func forget(memberID: UUID) {
        guard let rows = try? context.fetch(FetchDescriptor<CachedMember>()) else { return }
        for row in rows where row.id == memberID { context.delete(row) }
        try? context.save()
    }

    func clear() {
        try? Self.clear(in: context)
    }

    static func clear(in context: ModelContext) throws {
        try context.delete(model: CachedHousehold.self)
        try context.delete(model: CachedMember.self)
        try context.save()
    }
}
