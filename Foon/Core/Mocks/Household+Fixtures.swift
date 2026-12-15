import Foundation

extension UUID {
    /// The signed-in person in previews: Ann, the owner and a parent.
    static let previewUser = UUID(uuidString: "00000000-0000-0000-0000-0000000000f1")!
}

extension Household {
    static let sample = Household(
        id: UUID(uuidString: "00000000-0000-0000-0000-0000000000a0")!, name: "The Smiths", emoji: "🌮", owner: .previewUser
    )
}

extension Member {
    static func fixture(
        id: UUID = UUID(),
        householdID: UUID = Household.sample.id,
        firstName: String = "Sam",
        avatar: String? = nil,
        ageGroup: AgeGroup = .adult,
        guardian: Bool = false,
        role: MemberRole = .member,
        status: MemberStatus = .active,
        awayUntil: CalendarDay? = nil,
        userID: UUID? = nil
    ) -> Member {
        Member(
            id: id, householdID: householdID, firstName: firstName, avatar: avatar, ageGroup: ageGroup,
            guardian: guardian, role: role, status: status, awayUntil: awayUntil, userID: userID
        )
    }

    /// A family for previews: two parents, a grandparent who plans, a teen away at camp, and a kid.
    static let sampleFamily: [Member] = [
        .fixture(firstName: "Ann", avatar: "🦉", guardian: true, role: .planner, userID: .previewUser),
        .fixture(firstName: "Ben", avatar: "🐻", guardian: true),
        .fixture(firstName: "Grace", avatar: "🌻", role: .planner),
        .fixture(firstName: "Owen", avatar: "🦊", ageGroup: .kid, status: .away,
                 awayUntil: CalendarDay(year: 2026, month: 12, day: 20)),
        .fixture(firstName: "Nora", avatar: "🐢", ageGroup: .kid)
    ]
}

extension AttendanceTemplate {
    /// A school year with the kids out some nights, and a summer with everyone home.
    static func samples(for members: [Member]) -> [AttendanceTemplate] {
        let kids = members.filter { $0.ageGroup == .kid }.map { ($0.id, AttendanceDefaults(usuallyAway: [1, 3])) }
        return [
            AttendanceTemplate(id: UUID(), name: "School year", schedules: Dictionary(uniqueKeysWithValues: kids)),
            AttendanceTemplate(id: UUID(), name: "Summer", schedules: Dictionary(uniqueKeysWithValues: members.map {
                ($0.id, AttendanceDefaults())
            }))
        ]
    }
}

extension HouseholdClient {
    /// Serves a fixed household and family; writes echo back what was sent.
    static func preview(household: Household? = .sample, members: [Member] = Member.sampleFamily,
                        memberAway: [MemberAway] = []) -> HouseholdClient {
        HouseholdClient(
            myHousehold: { household },
            createHousehold: { name, emoji, _, _ in Household(id: UUID(), name: name, emoji: emoji, owner: .previewUser) },
            members: { _ in members },
            addMember: { householdID, draft in
                .fixture(householdID: householdID, firstName: draft.firstName, avatar: draft.avatar,
                         ageGroup: draft.ageGroup, guardian: draft.guardian, role: draft.role)
            },
            updateMember: { memberID, changes in
                (members.first { $0.id == memberID } ?? .fixture(id: memberID)).applying(changes)
            },
            createInvite: { _ in "THESM-7KQ4-M9XP" },
            redeemInvite: { _, _ in .invalid },
            invitedMemberIDs: { _ in [] },
            parentalConsentMemberIDs: { _ in [] },
            requestParentalConsent: { _, _ in .sent(requestID: UUID(), email: "ann@example.com", source: .account) },
            revokeParentalConsent: { _ in },
            // The sample family has a kid's milk allergy, so it agreed.
            allergyAlerts: { _ in .on },
            addAwayDates: { _, new in [new] },
            memberAway: { _ in memberAway },
            attendanceTemplates: { _ in AttendanceTemplate.samples(for: members) },
            familyStats: { _, _, _ in .sample },
            weekRecap: { _, _, _ in .sample(cooks: members) },
            triedNew: { _, _, _ in TriedNewDishes.samples(for: members) },
            engagement: { _, from, to in .sample(for: members, from: from, to: to) },
            yearRecap: { _, _, _ in .sample(members: members) },
            // One page of dinners, then nothing further back.
            dinnerMemories: { _, from, through in
                from < CalendarDay(.now).adding(days: -100) ? [] : MemoryLog.samples(through: through)
            },
            oldestDinnerLog: { _ in CalendarDay(.now).adding(days: -20) },
            // Email is on and Ann, an adult, may opt in; both start off.
            emailPreferences: { EmailPreferences(canOptIn: true, available: true) },
            setEmailPreference: { email, isOn, _, _ in
                var preferences = EmailPreferences(canOptIn: true, available: true)
                if email == .weeklyPlan { preferences.weeklyPlan = isOn } else { preferences.foundingUpdates = isOn }
                return preferences
            }
        )
    }
}

extension HouseholdStore {
    /// A store as Ann (owner, parent) sees it, once `load()` runs.
    static func preview(household: Household? = .sample) -> HouseholdStore {
        HouseholdStore(userID: .previewUser, client: .preview(household: household))
    }

    /// A store as someone else sees it: `members` should include them, with `userID: .previewUser`.
    static func preview(household: Household?, members: [Member], memberAway: [MemberAway]) -> HouseholdStore {
        HouseholdStore(userID: .previewUser, client: .preview(household: household, members: members, memberAway: memberAway))
    }
}
