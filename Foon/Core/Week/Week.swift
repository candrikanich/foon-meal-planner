import Foundation
import Supabase

/// One planned week: seven nights from the shopping day, each with who's expected home.
struct Week: Equatable, Sendable {
    let planID: UUID
    let start: CalendarDay
    var approvedAt: Date?
    var nights: [WeekNight]
    /// The approved list is behind a doubled or freezer night (`plans.list_stale`), kept by the server for every phone.
    var listStale = false
}

struct WeekNight: Identifiable, Equatable, Sendable {
    let id: UUID
    let date: CalendarDay
    var effort: NightEffort
    var dinnerTime: String?
    var mealID: UUID?
    var mealName: String?
    var quickPick: QuickPick?
    var locked: Bool
    /// Member id → expected home. Members without a row (added after the week was made) are left off.
    var attendance: [UUID: Bool]
    /// Who answered this night's check-in themselves. What they said is in `attendance`.
    var checkedIn: Set<UUID> = []
    /// The chip Build my week gave the pick ("Haven't had it in 3 weeks").
    var reason: String? = nil
    /// On a leftovers night planned by Double it: the night cooking twice as much. A night is doubled because one of these
    /// points at it, so there's nothing else to keep in step.
    var leftoversFrom: UUID? = nil
    /// The freezer stash item this night's dish comes from: already cooked, so nothing to cook or buy but its sides.
    var stashItemID: UUID? = nil
    /// A short note anyone in the family left on the night (#406). It stays with the night through Swap and Build.
    var note: String? = nil
    /// Who a planner handed each dinner job to for this night only (#409); the rest follows the rotation.
    var jobPicks: [DinnerJob: UUID] = [:]
}

/// One night's pick, as `set_nights` saves it. No meal and no quick pick clears the night.
struct NightUpdate: Equatable, Sendable, Encodable {
    let nightID: UUID
    var mealID: UUID?
    var quickPick: QuickPick?
    var reason: String?
    /// Saved locked when true (a tradition); unlocked otherwise.
    var locked: Bool?

    private enum CodingKeys: String, CodingKey {
        case nightID = "id"
        case mealID = "meal_id"
        case quickPick = "quick_pick"
        case reason, locked
    }
}

/// Reads and writes the planner's week. Planners own the plan, efforts, and attendance (row-level security).
struct WeekClient: Sendable {
    var week: @Sendable (_ householdID: UUID, _ start: CalendarDay) async throws -> Week?
    /// Builds the seven nights with attendance from everyone's usual schedule (`create_week`), or returns the week.
    var create: @Sendable (_ householdID: UUID, _ start: CalendarDay) async throws -> Week
    var setExpected: @Sendable (_ nightID: UUID, _ memberID: UUID, _ expected: Bool) async throws -> Void
    var setEffort: @Sendable (_ nightID: UUID, _ effort: NightEffort) async throws -> Void
    var setLocked: @Sendable (_ nightID: UUID, _ locked: Bool) async throws -> Void
    /// Saves several nights' picks in one transaction.
    var setNights: @Sendable (_ planID: UUID, _ nights: [NightUpdate]) async throws -> Void
    /// Swap: one night's pick and lock, set directly (a planner may swap a locked night).
    var setNight: @Sendable (_ night: NightUpdate, _ locked: Bool) async throws -> Void
    /// Approves the week and writes its weekly list in one transaction.
    var approve: @Sendable (_ planID: UUID, _ lines: [WeeklyList.Line]) async throws -> Void = { _, _ in }
    var traditions: @Sendable (_ householdID: UUID) async throws -> [Tradition] = { _ in [] }
    /// Sets or replaces a weekday's tradition; nil removes it.
    var setTradition: @Sendable (_ householdID: UUID, _ weekday: Int, _ tradition: Tradition?) async throws -> Void
        = { _, _, _ in }
    /// Double it (`double_it`): refused if either night isn't what this device saw.
    var doubleIt: @Sendable (_ request: DoubleItRequest) async throws -> Void = { _ in }
    /// Moves a dish to another night of the week, trading with what's there (`move_dish`), refused if either night isn't what
    /// this device saw.
    var moveDish: @Sendable (_ request: MoveDishRequest) async throws -> Void = { _ in }
    /// Takes the doubled night's leftovers night back to what it held (`undo_double_it`).
    var undoDouble: @Sendable (_ nightID: UUID) async throws -> Void = { _ in }
    /// Puts a stash item on a night (`use_freezer_item`), refused if someone else got there first.
    var useFreezerItem: @Sendable (_ nightID: UUID, _ itemID: UUID, _ reason: String) async throws -> Void = { _, _, _ in }
    /// The household's recent plan changes, newest first.
    var planChanges: @Sendable (_ householdID: UUID) async throws -> [PlanChange] = { _ in [] }
    /// Puts back what a night held before its last change (`undo_plan_change`), refused if that isn't safe any more.
    var undoPlanChange: @Sendable (_ changeID: Int64) async throws -> Void = { _ in }
    /// Sets a night's note, or removes it with nil (`set_night_note`). Any member may; the server keeps the limit.
    var setNote: @Sendable (_ nightID: UUID, _ note: String?) async throws -> Void = { _, _ in }
    /// Puts back the words before a note change (`undo_night_note`), refused if the note has changed since.
    var undoNote: @Sendable (_ changeID: Int64) async throws -> Void = { _ in }
    /// Hands a dinner job to someone for one night, or (nil) back to the rotation (`set_dinner_job_pick`). Planners only.
    var setJobPick: @Sendable (_ nightID: UUID, _ job: DinnerJob, _ memberID: UUID?) async throws -> Void = { _, _, _ in }
    /// Puts the picks back as they were before a job change (`undo_job_pick`), refused if they've changed since.
    var undoJobPick: @Sendable (_ changeID: Int64) async throws -> Void = { _ in }
}

extension WeekClient {
    static func live(_ client: SupabaseClient) -> WeekClient {
        let fetch: @Sendable (UUID, CalendarDay) async throws -> Week? = { householdID, start in
            let rows: [PlanWithNights] = try await client.from("plans")
                .select("id, week_start, approved_at, list_stale, plan_nights(\(PlanNightRow.columns))")
                .eq("household_id", value: householdID)
                .eq("week_start", value: start.isoString)
                .limit(1)
                .execute()
                .value
            return rows.first?.week
        }
        return WeekClient(
            week: fetch,
            create: { householdID, start in
                try await client.rpc(
                    "create_week", params: ["target_household": householdID.uuidString, "start_date": start.isoString]
                )
                .execute()
                guard let week = try await fetch(householdID, start) else { throw LibraryClientError.notAllowed }
                return week
            },
            setExpected: { nightID, memberID, expected in
                let updated: [IDOnly] = try await client.from("night_attendance")
                    .update(["expected": expected])
                    .eq("plan_night_id", value: nightID)
                    .eq("member_id", value: memberID)
                    .select("id")
                    .execute()
                    .value
                guard !updated.isEmpty else { throw LibraryClientError.notAllowed }
            },
            setEffort: { nightID, effort in
                let updated: [IDOnly] = try await client.from("plan_nights")
                    .update(["effort": effort.rawValue])
                    .eq("id", value: nightID)
                    .select("id")
                    .execute()
                    .value
                guard !updated.isEmpty else { throw LibraryClientError.notAllowed }
            },
            setLocked: { nightID, locked in
                let updated: [IDOnly] = try await client.from("plan_nights")
                    .update(["locked": locked])
                    .eq("id", value: nightID)
                    .select("id")
                    .execute()
                    .value
                guard !updated.isEmpty else { throw LibraryClientError.notAllowed }
            },
            setNights: { planID, nights in
                try await client.rpc("set_nights", params: SetNightsParams(targetPlan: planID, nights: nights)).execute()
            },
            setNight: { night, locked in
                let updated: [IDOnly] = try await client.from("plan_nights")
                    .update(NightPatch(update: night, locked: locked))
                    .eq("id", value: night.nightID)
                    .select("id")
                    .execute()
                    .value
                guard !updated.isEmpty else { throw LibraryClientError.notAllowed }
            },
            approve: { planID, lines in
                try await client.rpc("approve_plan", params: ApproveParams(targetPlan: planID, lines: lines)).execute()
            },
            traditions: { householdID in
                try await client.from("traditions")
                    .select("weekday, meal_id, quick_pick, name")
                    .eq("household_id", value: householdID)
                    .order("weekday")
                    .execute()
                    .value
            },
            setTradition: { householdID, weekday, tradition in
                guard let tradition else {
                    try await client.from("traditions").delete()
                        .eq("household_id", value: householdID).eq("weekday", value: weekday).execute()
                    return
                }
                try await client.rpc("set_tradition", params: SetTraditionParams(
                    householdID: householdID, weekday: weekday, tradition: tradition
                )).execute()
            },
            doubleIt: { request in
                try await client.rpc("double_it", params: request).execute()
            },
            moveDish: { request in
                try await client.rpc("move_dish", params: request).execute()
            },
            undoDouble: { nightID in
                try await client.rpc("undo_double_it", params: ["target_night": nightID.uuidString]).execute()
            },
            useFreezerItem: { nightID, itemID, reason in
                try await client.rpc("use_freezer_item", params: [
                    "target_night": nightID.uuidString, "target_item": itemID.uuidString, "night_reason": reason
                ]).execute()
            },
            planChanges: { householdID in
                try await client.from("plan_changes")
                    .select(PlanChange.columns)
                    .eq("household_id", value: householdID)
                    .order("id", ascending: false)
                    .limit(PlanActivity.fetchLimit)
                    .execute()
                    .value
            },
            undoPlanChange: { changeID in
                try await client.rpc("undo_plan_change", params: ["target_change": changeID]).execute()
            },
            setNote: { nightID, note in
                try await client.rpc("set_night_note", params: SetNoteParams(targetNight: nightID, newNote: note)).execute()
            },
            undoNote: { changeID in
                try await client.rpc("undo_night_note", params: ["target_change": changeID]).execute()
            },
            setJobPick: { nightID, job, memberID in
                try await client.rpc("set_dinner_job_pick", params: SetJobPickParams(
                    targetNight: nightID, job: job.rawValue, targetMember: memberID
                )).execute()
            },
            undoJobPick: { changeID in
                try await client.rpc("undo_job_pick", params: ["target_change": changeID]).execute()
            }
        )
    }
}

private struct SetNoteParams: Encodable, Sendable {
    let targetNight: UUID
    let newNote: String?

    enum CodingKeys: String, CodingKey {
        case targetNight = "target_night"
        case newNote = "new_note"
    }

    /// A removed note goes as an explicit null, which the function reads as blank.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(targetNight, forKey: .targetNight)
        try container.encode(newNote, forKey: .newNote)
    }
}

private struct SetJobPickParams: Encodable, Sendable {
    let targetNight: UUID
    let job: String
    let targetMember: UUID?

    enum CodingKeys: String, CodingKey {
        case job
        case targetNight = "target_night"
        case targetMember = "target_member"
    }

    /// Handing it back goes as an explicit null, which the function reads as "the rotation's again".
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(targetNight, forKey: .targetNight)
        try container.encode(job, forKey: .job)
        try container.encode(targetMember, forKey: .targetMember)
    }
}

struct ApproveParams: Encodable, Sendable {
    struct Line: Encodable, Sendable {
        let line: WeeklyList.Line

        enum CodingKeys: String, CodingKey {
            case itemID = "item_id"
            case quantity, note, staple
            case nightIDs = "night_ids"
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(line.itemID, forKey: .itemID)
            try container.encodeIfPresent(line.quantity, forKey: .quantity)
            try container.encodeIfPresent(line.note, forKey: .note)
            try container.encode(line.isStaple, forKey: .staple)
            try container.encode(line.nightIDs.map(\.uuidString).sorted(), forKey: .nightIDs)
        }
    }

    let targetPlan: UUID
    let lines: [Line]

    init(targetPlan: UUID, lines: [WeeklyList.Line]) {
        self.targetPlan = targetPlan
        self.lines = lines.map(Line.init)
    }

    enum CodingKeys: String, CodingKey {
        case targetPlan = "target_plan"
        case lines
    }
}

/// Every argument sent, nulls included: PostgREST matches functions by argument names.
private struct SetTraditionParams: Encodable, Sendable {
    let householdID: UUID
    let weekday: Int
    let tradition: Tradition

    enum CodingKeys: String, CodingKey {
        case householdID = "target_household"
        case weekday = "tradition_weekday"
        case meal = "tradition_meal"
        case quickPick = "tradition_quick_pick"
        case name = "tradition_name"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(householdID, forKey: .householdID)
        try container.encode(weekday, forKey: .weekday)
        try container.encode(tradition.pick.mealID, forKey: .meal)
        try container.encode(tradition.pick.quickPick, forKey: .quickPick)
        try container.encode(tradition.name, forKey: .name)
    }
}

/// Every column written, nulls included, so a swap from a meal to a quick pick clears the meal.
private struct NightPatch: Encodable, Sendable {
    let update: NightUpdate
    let locked: Bool

    enum CodingKeys: String, CodingKey {
        case mealID = "meal_id"
        case quickPick = "quick_pick"
        case reason, locked
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(update.mealID, forKey: .mealID)
        try container.encode(update.quickPick, forKey: .quickPick)
        try container.encode(update.reason, forKey: .reason)
        try container.encode(locked, forKey: .locked)
    }
}

private struct SetNightsParams: Encodable, Sendable {
    let targetPlan: UUID
    let nights: [NightUpdate]

    enum CodingKeys: String, CodingKey {
        case targetPlan = "target_plan"
        case nights
    }
}

private struct IDOnly: Decodable, Sendable {
    let id: UUID
}

/// One `plan_nights` row with its meal's name and attendance, as `plans` and the after-dinner card select it.
struct PlanNightRow: Decodable, Sendable {
    struct Meal: Decodable, Sendable { let name: String }
    struct Attendance: Decodable, Equatable, Sendable {
        init(memberID: UUID, expected: Bool, checkedInAt: Date? = nil) {
            (self.memberID, self.expected, self.checkedInAt) = (memberID, expected, checkedInAt)
        }

        let memberID: UUID
        let expected: Bool
        let checkedInAt: Date?

        enum CodingKeys: String, CodingKey {
            case expected
            case memberID = "member_id"
            case checkedInAt = "checked_in_at"
        }
    }

    /// The columns to select for it.
    static let columns = """
        id, date, effort, dinner_time, meal_id, quick_pick, locked, reason, leftovers_from, stash_item_id, note, job_picks, meals(name), \
        night_attendance(member_id, expected, checked_in_at)
        """

    let id: UUID
    let date: CalendarDay
    let effort: NightEffort
    let dinnerTime: String?
    let mealID: UUID?
    let quickPick: QuickPick?
    let locked: Bool
    let reason: String?
    let leftoversFrom: UUID?
    let stashItemID: UUID?
    let note: String?
    let jobPicks: [String: String]?
    let meals: Meal?
    let nightAttendance: [Attendance]

    enum CodingKeys: String, CodingKey {
        case id, date, effort, locked, reason, meals, note
        case jobPicks = "job_picks"
        case dinnerTime = "dinner_time"
        case mealID = "meal_id"
        case quickPick = "quick_pick"
        case leftoversFrom = "leftovers_from"
        case stashItemID = "stash_item_id"
        case nightAttendance = "night_attendance"
    }

    var night: WeekNight {
        WeekNight(id: id, date: date, effort: effort, dinnerTime: dinnerTime, mealID: mealID, mealName: meals?.name,
                  quickPick: quickPick, locked: locked,
                  attendance: Dictionary(nightAttendance.map { ($0.memberID, $0.expected) },
                                         uniquingKeysWith: { first, _ in first }),
                  checkedIn: Set(nightAttendance.filter { $0.checkedInAt != nil }.map(\.memberID)),
                  reason: reason, leftoversFrom: leftoversFrom, stashItemID: stashItemID, note: note,
                  jobPicks: DinnerJobs.picks(from: jobPicks))
    }
}

private struct PlanWithNights: Decodable, Sendable {
    let id: UUID
    let weekStart: CalendarDay
    let approvedAt: Date?
    let listStale: Bool
    let planNights: [PlanNightRow]

    enum CodingKeys: String, CodingKey {
        case id
        case weekStart = "week_start"
        case approvedAt = "approved_at"
        case listStale = "list_stale"
        case planNights = "plan_nights"
    }

    var week: Week {
        Week(planID: id, start: weekStart, approvedAt: approvedAt,
             nights: planNights.sorted { $0.date < $1.date }.map(\.night), listStale: listStale)
    }
}
