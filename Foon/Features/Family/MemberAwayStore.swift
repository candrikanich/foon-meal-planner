import Foundation
import Supabase

extension HouseholdStore {
    /// Whose away dates this person can set: anyone for a planner, themselves for an adult, and the kids for a parent.
    var membersWithAwayDatesTheyCanSet: [Member] {
        visibleMembers.filter { MemberAway.mayEdit($0, me: me, isPlanner: isPlanner, isParent: canManagePeople) }
    }
}

/// Away stretches for one person (docs/spec.md → Away dates, #404): who has one coming up, and adding and removing them.
/// The server decides who may and puts the person out of those nights; this keeps the list and says what went wrong.
@MainActor @Observable
final class MemberAwayStore {
    private(set) var stretches: [MemberAway] = []
    private(set) var errorMessage: String?
    private let client: HouseholdClient

    init(client: HouseholdClient) {
        self.client = client
    }

    /// Quiet on failure: the list stays as it was, since offline is normal and the household itself loads separately.
    func load(householdID: UUID) async {
        guard let loaded = try? await client.memberAway(householdID) else { return }
        stretches = loaded
    }

    func reset() {
        stretches = []
        errorMessage = nil
    }

    func clearError() {
        errorMessage = nil
    }

    func add(_ nights: AwayDates, for member: Member) async -> Bool {
        do {
            let saved = try await client.addMemberAway(member.id, nights)
            stretches = stretches.filter { $0.id != saved.id } + [saved]
            errorMessage = nil
            return true
        } catch {
            errorMessage = message(for: error, name: member.firstName)
            return false
        }
    }

    func remove(_ stretch: MemberAway, for member: Member) async -> Bool {
        do {
            try await client.removeMemberAway(stretch.id)
            stretches = stretches.filter { $0.id != stretch.id }
            errorMessage = nil
            return true
        } catch {
            // Already gone, from another phone: it isn't in the list any more either.
            if (error as? PostgrestError)?.code == "P0002" { stretches = stretches.filter { $0.id != stretch.id } }
            errorMessage = message(for: error, name: member.firstName)
            return false
        }
    }

    private func message(for error: Error, name: String) -> String {
        switch (error as? PostgrestError)?.code {
        case "42501": String(localized: "You can't change \(name)'s away dates.")
        case "22023": String(localized: "Those dates didn't work. The last night has to be on or after the first, up to a year later, and not already over.")
        case "P0002": String(localized: "Those away dates are already gone.")
        default: String(localized: "Couldn't save the away dates. Check your connection and try again.")
        }
    }
}
