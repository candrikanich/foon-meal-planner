import Foundation

/// One night's pick changing (`plan_changes`), written by a trigger on the server whoever made the write. Anyone in the
/// family reads these; only planners undo one.
struct PlanChange: Identifiable, Equatable, Sendable {
    /// Text on the server, so an entry this build doesn't know decodes with no kind, and isn't shown.
    enum Kind: String, Sendable {
        case pick, doubled, freezer, away, follow, undo, move, note, job
        case undoDouble = "undo_double"
        case undoMove = "undo_move"
        case noteUndo = "note_undo"
        case jobUndo = "job_undo"

        /// A note change isn't the night moving: the pick's Undo looks past it.
        var isNote: Bool { self == .note || self == .noteUndo }
        /// Nor is someone handing a dinner job over (#409).
        var isJob: Bool { self == .job || self == .jobUndo }
    }

    struct Held: Equatable, Sendable {
        var mealID: UUID?
        var mealName: String?
        var quickPick: QuickPick?
    }

    let id: Int64
    let nightID: UUID
    let nightDate: CalendarDay
    /// Nil when the system moved the night, or the write had no profile behind it.
    let actorID: UUID?
    let kind: Kind?
    /// For Double it and what follows from it: the night cooking twice as much.
    var linkedDate: CalendarDay?
    var before = Held()
    var after = Held()
    /// For a note change: the words before and after, and nil for none.
    var beforeNote: String? = nil
    var afterNote: String? = nil
    /// For a job change: who had each dinner job by hand before and after.
    var beforeJobPicks: [DinnerJob: UUID] = [:]
    var afterJobPicks: [DinnerJob: UUID] = [:]
    let afterLocked: Bool
    /// A plain change with no link on the night when it was made.
    let restorable: Bool
    /// The statement it came from, so a whole Build shares one.
    let createdAt: Date
}

extension PlanChange: Decodable {
    private struct Meal: Decodable { let name: String }
    private struct Night: Decodable { let date: CalendarDay }

    /// The columns to select, with the dish names and the night's date.
    static let columns = """
        id, night_id, actor_member_id, kind, linked_date, before_meal_id, before_quick_pick, after_meal_id, after_quick_pick, \
        before_note, after_note, before_job_picks, after_job_picks, after_locked, restorable, created_at, plan_nights(date), \
        before_meal:meals!plan_changes_before_meal_fkey(name), after_meal:meals!plan_changes_after_meal_fkey(name)
        """

    private enum CodingKeys: String, CodingKey {
        case id, kind, restorable
        case nightID = "night_id"
        case actorID = "actor_member_id"
        case linkedDate = "linked_date"
        case beforeMealID = "before_meal_id"
        case beforeQuickPick = "before_quick_pick"
        case afterMealID = "after_meal_id"
        case afterQuickPick = "after_quick_pick"
        case beforeNote = "before_note"
        case afterNote = "after_note"
        case beforeJobPicks = "before_job_picks"
        case afterJobPicks = "after_job_picks"
        case afterLocked = "after_locked"
        case createdAt = "created_at"
        case night = "plan_nights"
        case beforeMeal = "before_meal"
        case afterMeal = "after_meal"
    }

    init(from decoder: any Decoder) throws {
        let row = try decoder.container(keyedBy: CodingKeys.self)
        id = try row.decode(Int64.self, forKey: .id)
        nightID = try row.decode(UUID.self, forKey: .nightID)
        nightDate = try row.decode(Night.self, forKey: .night).date
        actorID = try row.decodeIfPresent(UUID.self, forKey: .actorID)
        kind = try Kind(rawValue: row.decode(String.self, forKey: .kind))
        linkedDate = try row.decodeIfPresent(CalendarDay.self, forKey: .linkedDate)
        before = Held(mealID: try row.decodeIfPresent(UUID.self, forKey: .beforeMealID),
                      mealName: try row.decodeIfPresent(Meal.self, forKey: .beforeMeal)?.name,
                      quickPick: try row.decodeIfPresent(QuickPick.self, forKey: .beforeQuickPick))
        after = Held(mealID: try row.decodeIfPresent(UUID.self, forKey: .afterMealID),
                     mealName: try row.decodeIfPresent(Meal.self, forKey: .afterMeal)?.name,
                     quickPick: try row.decodeIfPresent(QuickPick.self, forKey: .afterQuickPick))
        beforeNote = try row.decodeIfPresent(String.self, forKey: .beforeNote)
        afterNote = try row.decodeIfPresent(String.self, forKey: .afterNote)
        beforeJobPicks = DinnerJobs.picks(from: try row.decodeIfPresent([String: String].self, forKey: .beforeJobPicks))
        afterJobPicks = DinnerJobs.picks(from: try row.decodeIfPresent([String: String].self, forKey: .afterJobPicks))
        afterLocked = try row.decode(Bool.self, forKey: .afterLocked)
        restorable = try row.decode(Bool.self, forKey: .restorable)
        createdAt = try row.decode(Date.self, forKey: .createdAt)
    }
}

/// What the activity list and a night's detail show, worked out from the rows.
enum PlanActivity {
    /// As many rows as a device reads. The server keeps eight weeks, and a busy family stays well under this.
    static let fetchLimit = 300

    /// A line in the activity view: one change, or everything a Build wrote at once.
    struct Entry: Identifiable, Equatable, Sendable {
        var changes: [PlanChange]
        var id: Int64 { changes[0].id }
    }

    /// Newest first, as read. Nights a single statement planned together are one entry, wherever the system's own moves fall
    /// among them. A move, or the undo of one, writes a row for each of its two nights, and shows as one entry. At the fetch limit the oldest statement may be cut short, and a count of part of a Build would be false,
    /// so it's left off.
    static func entries(_ changes: [PlanChange], limit: Int = fetchLimit) -> [Entry] {
        var known = changes.filter { $0.kind != nil }
        if changes.count >= limit, let oldest = changes.last?.createdAt {
            known.removeAll { $0.createdAt == oldest }
        }
        var entries: [Entry] = []
        for change in known {
            if let kind = change.kind, groups.contains(kind), let index = entries.firstIndex(where: {
                $0.changes[0].kind == kind && $0.changes[0].createdAt == change.createdAt
                    && $0.changes[0].actorID == change.actorID
            }) {
                entries[index].changes.append(change)
            } else {
                entries.append(Entry(changes: [change]))
            }
        }
        return entries
    }

    private static let groups: Set<PlanChange.Kind> = [.pick, .move, .undoMove]

    /// One night's changes, newest first, leaving out kinds this build doesn't know.
    static func changes(on nightID: UUID, in changes: [PlanChange]) -> [PlanChange] {
        changes.filter { $0.nightID == nightID && $0.kind != nil }
    }

    /// The other night's row of a move: same statement, same person. Nil when it isn't in what was read.
    static func partner(of change: PlanChange, in changes: [PlanChange]) -> PlanChange? {
        let others = changes.filter {
            $0.kind == change.kind && $0.id != change.id && $0.createdAt == change.createdAt && $0.actorID == change.actorID
        }
        return others.count == 1 ? others[0] : nil
    }

    /// Whether to offer Undo on a move: both nights still hold what the pair says, each row is its night's newest, and
    /// neither night is past, logged, away or tangled in a link. The server asks all of this again under a lock, and the
    /// undo trades the two nights back as one.
    static func canUndoMove(_ change: PlanChange, among changes: [PlanChange], nights: [WeekNight], logged: Set<UUID>,
                            away: [AwayDates], today: CalendarDay, library: [LibraryMeal]) -> Bool {
        guard change.kind == .move, let other = partner(of: change, in: changes) else { return false }
        return [change, other].allSatisfy { row in
            guard let night = nights.first(where: { $0.id == row.nightID }),
                  changes.first(where: { $0.nightID == row.nightID && $0.kind?.isNote == false && $0.kind?.isJob == false })?.id == row.id else { return false }
            return row.after.mealID == night.mealID && row.after.quickPick == night.quickPick
                && row.afterLocked == night.locked
                && night.date >= today && !logged.contains(night.id)
                && night.leftoversFrom == nil
                && !night.readsAway(in: away, today: today)
                && (row.before.mealID.map { id in library.contains { $0.id == id && $0.status.isInRotation } } ?? true)
        }
    }

    /// The night's newest change to its pick, which a planner's Undo is about: a note after it doesn't count as the night
    /// having moved, on the server or here.
    static func newestPickChange(in nightChanges: [PlanChange]) -> PlanChange? {
        nightChanges.first { $0.kind?.isNote == false && $0.kind?.isJob == false }
    }

    /// Whether to offer a planner Undo on a night's newest job change: only while the night still holds those picks, and
    /// only if nothing later has changed them. The server asks again under a lock.
    static func canUndoJob(_ nightChanges: [PlanChange], on night: WeekNight, today: CalendarDay) -> PlanChange? {
        guard let newest = nightChanges.first(where: { $0.kind?.isJob == true }), newest.kind == .job,
              night.date >= today, night.jobPicks == newest.afterJobPicks else { return nil }
        return newest
    }

    /// Whether to offer Undo on a night's newest note change, to anyone: only while the night still holds those words, and
    /// only if no later note change has been made. The server asks again under a lock.
    static func canUndoNote(_ nightChanges: [PlanChange], on night: WeekNight, today: CalendarDay) -> PlanChange? {
        guard let newest = nightChanges.first(where: { $0.kind?.isNote == true }), newest.kind == .note,
              NightNote.canEdit(night, today: today), night.note == newest.afterNote else { return nil }
        return newest
    }

    /// Whether to offer Undo on a night's newest change: the server asks all of this again under a lock. Only if the night
    /// still holds what it says, and never around a link, a logged dinner, away dates, or a dish that's left rotation.
    static func canUndo(_ change: PlanChange, on night: WeekNight, nights: [WeekNight], isLogged: Bool, away: [AwayDates],
                        today: CalendarDay, library: [LibraryMeal]) -> Bool {
        change.kind == .pick && change.restorable
            && change.after.mealID == night.mealID && change.after.quickPick == night.quickPick
            && change.afterLocked == night.locked
            && night.date >= today && !isLogged
            && night.leftoversFrom == nil && night.stashItemID == nil
            && !nights.contains { $0.leftoversFrom == night.id }
            && !away.contains { $0.contains(night.date) }
            && (change.before.mealID.map { id in library.contains { $0.id == id && $0.status.isInRotation } } ?? true)
    }
}

/// The plain-language lines. Food and first names, and Foon when Foon did it.
enum PlanChangeText {
    /// "Dad", or "Former member" for someone removed, as elsewhere. The log's foreign key says they existed, so someone
    /// missing from a loaded family has been removed too. "Someone" with no family loaded, or no profile behind the write.
    private static func who(_ actorID: UUID?, members: [Member]) -> String {
        guard let actorID, !members.isEmpty else { return String(localized: "Someone") }
        guard let member = members.first(where: { $0.id == actorID }), member.status != .removed else {
            return String(localized: "Former member")
        }
        return member.firstName
    }

    /// "Tuesday" for the week ahead, and with the date for a night further off or gone by, since a week of entries can name
    /// two Tuesdays.
    static func day(_ date: CalendarDay, today: CalendarDay, calendar: Calendar) -> String {
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide)
        let shown = date.date(in: calendar)
        guard date >= today, date < today.adding(days: 7, calendar: calendar) else {
            return shown.formatted(style.month(.abbreviated).day())
        }
        return shown.formatted(style)
    }

    private static func held(_ held: PlanChange.Held) -> String? {
        held.mealName ?? held.quickPick.map(DayCardText.quickPickLabel)
    }

    static func line(_ entry: PlanActivity.Entry, members: [Member], today: CalendarDay, calendar: Calendar) -> String {
        guard entry.changes.count > 1 else {
            return line(entry.changes[0], members: members, today: today, calendar: calendar)
        }
        let name = who(entry.changes[0].actorID, members: members)
        if entry.changes[0].kind == .move || entry.changes[0].kind == .undoMove {
            return pairLine(entry.changes[0], entry.changes[1], name: name, today: today, calendar: calendar)
        }
        return String(localized: "\(name) planned \(entry.changes.count) nights",
                      comment: "Activity: a whole Build or Fill. The person's first name, then how many nights")
    }

    /// Both nights of a move: where a dish went when one night was left empty, and a trade when neither was.
    private static func pairLine(_ first: PlanChange, _ second: PlanChange, name: String, today: CalendarDay,
                                 calendar: Calendar) -> String {
        let nights = [first, second].sorted { $0.nightDate < $1.nightDate }
        let days = nights.map { day($0.nightDate, today: today, calendar: calendar) }
        if first.kind == .undoMove {
            return String(localized: "\(name) put \(days[0]) and \(days[1]) back",
                          comment: "Activity: undoing a move. The person, then the two nights")
        }
        if let emptied = nights.first(where: { held($0.after) == nil }), let dish = held(emptied.before),
           let target = nights.first(where: { $0.id != emptied.id }) {
            let from = day(emptied.nightDate, today: today, calendar: calendar)
            let to = day(target.nightDate, today: today, calendar: calendar)
            return String(localized: "\(name) moved \(dish) from \(from) to \(to)",
                          comment: "Activity: the person, the dish, the night it left, the night it went to")
        }
        return String(localized: "\(name) traded \(days[0]) and \(days[1])",
                      comment: "Activity: two nights' dinners changed places. The person, then the two nights")
    }

    static func line(_ change: PlanChange, members: [Member], today: CalendarDay, calendar: Calendar) -> String {
        let name = who(change.actorID, members: members)
        let night = day(change.nightDate, today: today, calendar: calendar)
        let after = held(change.after)
        let linked = change.linkedDate.map { day($0, today: today, calendar: calendar) }
        switch change.kind {
        case .doubled:
            guard let linked else { return String(localized: "\(name) planned leftovers on \(night)") }
            return String(localized: "\(name) doubled \(linked)'s dinner, with leftovers on \(night)",
                          comment: "Activity: the person, the night cooking twice as much, the leftovers night")
        case .undoDouble:
            return String(localized: "\(name) undid Double it on \(night)")
        case .freezer:
            guard let after else { return String(localized: "\(name) planned \(night) from the freezer") }
            return String(localized: "\(name) put \(after) from the freezer on \(night)",
                          comment: "Activity: the person, the dish, the night")
        case .away:
            return String(localized: "Foon cleared \(night) for away dates")
        case .follow:
            guard let linked else {
                return after.map { String(localized: "Foon put \(night) back to \($0)") } ?? String(localized: "Foon cleared \(night)")
            }
            guard let after else { return String(localized: "Foon cleared \(night) when \(linked)'s dinner changed") }
            return String(localized: "Foon put \(night) back to \(after) when \(linked)'s dinner changed",
                          comment: "Activity: a leftovers night going back. The night, what it holds now, the doubled night")
        case .move:
            guard let after else {
                return held(change.before).map { String(localized: "\(name) moved \($0) off \(night)") }
                    ?? String(localized: "\(name) moved a dinner on \(night)")
            }
            return String(localized: "\(name) moved \(after) to \(night)",
                          comment: "Activity: the person, the dish, the night it went to")
        case .undoMove:
            guard let after else { return String(localized: "\(name) put \(night) back to empty") }
            return String(localized: "\(name) put \(after) back on \(night)",
                          comment: "Activity: undoing a move. The person, the dish, the night")
        case .undo:
            guard let after else { return String(localized: "\(name) undid the last change to \(night), so it's empty again") }
            return String(localized: "\(name) undid the last change to \(night), back to \(after)",
                          comment: "Activity: the person, the night, what it holds now")
        case .note:
            return noteLine(change, name: name, night: night)
        case .noteUndo:
            return String(localized: "\(name) undid the note on \(night)",
                          comment: "Activity: the person, then the night, as in Dad undid the note on Tuesday")
        case .job:
            return jobLine(change, name: name, night: night, members: members)
        case .jobUndo:
            return String(localized: "\(name) undid a dinner job change on \(night)",
                          comment: "Activity: the person, then the night, as in Dad undid a dinner job change on Tuesday")
        case .pick, nil:
            guard let after else { return String(localized: "\(name) cleared \(night)") }
            guard held(change.before) != nil else {
                return String(localized: "\(name) planned \(after) on \(night)",
                              comment: "Activity: the person, the dish, the night")
            }
            return String(localized: "\(name) swapped \(night) to \(after)",
                          comment: "Activity: the person, the night, what it holds now, as in Dad swapped Tuesday to Tacos")
        }
    }

    /// The button on a night's detail after a move: both nights go back.
    static func undoMoveTitle(_ change: PlanChange, _ other: PlanChange, today: CalendarDay, calendar: Calendar) -> String {
        let days = [change, other].map(\.nightDate).sorted().map { day($0, today: today, calendar: calendar) }
        return String(localized: "Undo: put \(days[0]) and \(days[1]) back",
                      comment: "Button on a night's detail after a dish was moved, with the two nights it goes back between")
    }

    private static func noteLine(_ change: PlanChange, name: String, night: String) -> String {
        guard let note = change.afterNote else {
            return String(localized: "\(name) removed the note from \(night)",
                          comment: "Activity: the person, then the night, as in Dad removed the note from Tuesday")
        }
        guard change.beforeNote != nil else {
            return String(localized: "\(name) added a note to \(night): \(note)",
                          comment: "Activity: the person, the night, and the note's words")
        }
        return String(localized: "\(name) changed the note on \(night) to: \(note)",
                      comment: "Activity: the person, the night, and the note's new words")
    }

    /// What changed in the picks: a job handed to someone, or handed back to the rotation. One job at a time on the server.
    private static func jobLine(_ change: PlanChange, name: String, night: String, members: [Member]) -> String {
        let changed = DinnerJob.allCases.first { change.beforeJobPicks[$0] != change.afterJobPicks[$0] }
        guard let job = changed else {
            return String(localized: "\(name) changed the dinner jobs on \(night)",
                          comment: "Activity: the person, then the night")
        }
        guard let pick = change.afterJobPicks[job] else {
            return String(localized: "\(name) put \(job.title) on \(night) back in the rotation",
                          comment: "Activity: the person, the dinner job (like Do the dishes), the night")
        }
        let person = who(pick, members: members)
        return String(localized: "\(name) gave \(job.title) on \(night) to \(person)",
                      comment: "Activity: the person, the dinner job (like Do the dishes), the night, who has it")
    }

    /// The button for a job change.
    static func undoJobTitle(_ change: PlanChange) -> String {
        guard !change.beforeJobPicks.isEmpty else { return String(localized: "Undo: back to the rotation") }
        return String(localized: "Undo: back to the earlier jobs")
    }

    /// The button for a note change.
    static func undoNoteTitle(_ change: PlanChange) -> String {
        guard change.beforeNote != nil else { return String(localized: "Undo: remove the note") }
        return String(localized: "Undo: back to the earlier note")
    }

    /// The button on a night's detail.
    static func undoTitle(_ change: PlanChange) -> String {
        guard let before = held(change.before) else { return String(localized: "Undo: leave it empty") }
        return String(localized: "Undo: back to \(before)", comment: "Button on a night's detail, with the dish it held before")
    }
}
