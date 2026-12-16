import Foundation

/// A helper task for a night (docs/spec.md → Dinner jobs). The server knows the same keys.
enum DinnerJob: String, CaseIterable, Sendable {
    case setTable = "set_table"
    case clearTable = "clear_table"
    case dishes

    var title: String {
        switch self {
        case .setTable: String(localized: "Set the table", comment: "A dinner job")
        case .clearTable: String(localized: "Clear the table", comment: "A dinner job")
        case .dishes: String(localized: "Do the dishes", comment: "A dinner job")
        }
    }
}

/// How the turns go round (#409): a new person each night, or the same person for a job all week.
enum DinnerRotation: String, CaseIterable, Sendable {
    case night
    case week

    var title: String {
        switch self {
        case .night: String(localized: "Each night", comment: "How dinner jobs rotate: someone new every night")
        case .week: String(localized: "Each week", comment: "How dinner jobs rotate: the same person for a job all week")
        }
    }
}

/// `households.settings.dinner_jobs`. Off until a planner picks a job. Lists who's left out, not who's in, so someone new
/// joins the rotation without anyone having to remember. A job from a newer app is ignored here and kept on the server.
struct DinnerJobSettings: Equatable, Sendable, Decodable {
    var jobs: Set<DinnerJob> = []
    var leftOut: Set<UUID> = []
    /// Each night until a planner says otherwise; a value from a newer app reads as each night.
    var rotation: DinnerRotation = .night

    init(jobs: Set<DinnerJob> = [], leftOut: Set<UUID> = [], rotation: DinnerRotation = .night) {
        self.jobs = jobs
        self.leftOut = leftOut
        self.rotation = rotation
    }

    private enum CodingKeys: String, CodingKey {
        case jobs
        case leftOut = "left_out"
        case rotation
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let jobs = ((try? container.decodeIfPresent([String].self, forKey: .jobs)) ?? nil) ?? []
        self.jobs = Set(jobs.compactMap(DinnerJob.init(rawValue:)))
        let leftOut = ((try? container.decodeIfPresent([String].self, forKey: .leftOut)) ?? nil) ?? []
        self.leftOut = Set(leftOut.compactMap(UUID.init(uuidString:)))
        let rotation = ((try? container.decodeIfPresent(String.self, forKey: .rotation)) ?? nil) ?? ""
        self.rotation = DinnerRotation(rawValue: rotation) ?? .night
    }
}

/// Who does what each night. The rotation is a pure function of the week, so every phone shows the same thing, and there's
/// nothing to check off, miss, or keep score of. Skipping one is between you and whoever you trade with. The only thing stored
/// is a planner's hand pick for one night and one job (`WeekNight.jobPicks`, #409), laid over the rotation afterwards, so the
/// turns around it come out exactly as they would have.
enum DinnerJobs {
    struct Assignment: Equatable, Sendable {
        let job: DinnerJob
        let memberID: UUID
        /// A planner handed it over for this night, rather than the rotation.
        var byHand = false
    }

    /// A job on a night's sheet and who has it.
    struct Row: Equatable, Identifiable {
        let job: DinnerJob
        let member: Member
        let byHand: Bool
        var id: DinnerJob { job }
    }

    /// Who takes turns: the family, minus who eats separately and who a planner left out. By id, so it doesn't depend on
    /// the order a phone has them in.
    static func rotation(members: [Member], settings: DinnerJobSettings) -> [UUID] {
        members.filter { $0.status != .removed && !$0.eatsSeparately && !settings.leftOut.contains($0.id) }
            .map(\.id)
            .sorted { $0.uuidString < $1.uuidString }
    }

    /// A night with something to set the table for. Not when you're out or fending for yourselves, not an empty night (it
    /// would say something that isn't known yet), and not an away night.
    static func hasJobs(_ night: WeekNight, away: [AwayDates], today: CalendarDay) -> Bool {
        guard !night.readsAway(in: away, today: today) else { return false }
        if night.mealID != nil { return true }
        switch night.quickPick {
        case .leftovers, .takeout, .freezerRaid: return true
        case .eatOut, .fendForYourselves, nil: return false
        }
    }

    /// Goes through the week in order, and gives each job to whoever home has done least this week, then that job least,
    /// so people home the same nights stay even, and someone back from being out takes the next turn. Who starts moves on
    /// each week. The night's cook has nothing to do, and nobody gets two jobs in a night. With too few people, the job done
    /// least this week goes first, so it's a different job that doesn't show each night, not always the same one.
    static func assign(nights: [WeekNight], settings: DinnerJobSettings, members: [Member], cooks: [UUID: UUID],
                       away: [AwayDates], today: CalendarDay) -> [UUID: [Assignment]] {
        let jobs = DinnerJob.allCases.filter(settings.jobs.contains)
        let sorted = nights.sorted { $0.date < $1.date }
        let people = rotation(members: members, settings: settings)
        guard !jobs.isEmpty, !people.isEmpty, let first = sorted.first else { return [:] }

        let shift = weekNumber(first.date) % people.count
        let order = Array(people[shift...] + people[..<shift])
        // Each week: a job has one person for the whole week, and the week after, the next one along.
        let weekOwners = Dictionary(uniqueKeysWithValues: jobs.enumerated().map { ($0.element, order[$0.offset % order.count]) })
        var total: [UUID: Int] = [:]
        var perJob: [DinnerJob: [UUID: Int]] = [:]
        var jobTurns: [DinnerJob: Int] = [:]
        var assigned: [UUID: [Assignment]] = [:]

        for night in sorted where hasJobs(night, away: away, today: today) {
            var free = order.filter { night.attendance[$0] == true && $0 != cooks[night.id] }
            let leastDoneFirst = jobs.enumerated()
                .sorted { (jobTurns[$0.element, default: 0], $0.offset) < (jobTurns[$1.element, default: 0], $1.offset) }
                .map(\.element)
            var tonight: [Assignment] = []
            var pending = Set(leastDoneFirst)
            for job in leastDoneFirst {
                pending.remove(job)
                let owner = settings.rotation == .week ? free.firstIndex(of: weekOwners[job] ?? order[0]) : nil
                // A cover for an owner who can't do it never takes another job's owner who's home to do their own.
                let held = settings.rotation == .week ? Set(pending.compactMap { weekOwners[$0] }) : []
                let next = owner.map { (offset: $0, element: free[$0]) }
                    ?? free.enumerated().filter({ !held.contains($0.element) }).min { lhs, rhs in
                    let left = (total[lhs.element, default: 0], perJob[job]?[lhs.element] ?? 0, lhs.offset)
                    let right = (total[rhs.element, default: 0], perJob[job]?[rhs.element] ?? 0, rhs.offset)
                    return left < right
                }
                guard let next else { break }
                free.remove(at: next.offset)
                total[next.element, default: 0] += 1
                perJob[job, default: [:]][next.element, default: 0] += 1
                jobTurns[job, default: 0] += 1
                tonight.append(Assignment(job: job, memberID: next.element))
            }
            if !tonight.isEmpty {
                assigned[night.id] = jobs.compactMap { job in tonight.first { $0.job == job } }
            }
        }
        return assigned
    }

    /// The week's jobs, for the card and the night's detail.
    static func forWeek(nights: [WeekNight], settings: DinnerJobSettings, members: [Member], claims: [NightClaim],
                        away: [AwayDates], today: CalendarDay) -> [UUID: [Assignment]] {
        guard !settings.jobs.isEmpty else { return [:] }
        let cooks = NightClaims.cooks(nights: nights, claims: claims, members: members, away: away, today: today)
        let rotation = assign(nights: nights, settings: settings, members: members, cooks: cooks, away: away, today: today)
        return handPicked(over: rotation, nights: nights, settings: settings, members: members, away: away, today: today)
    }

    /// A planner's picks laid over the rotation, for their own night and job only. A pick that doesn't fit any more (the
    /// job's off, the person's gone, the night has nothing to set a table for) is left out, and comes back if things do.
    /// Someone can end up with two jobs that night: the planner chose it.
    static func handPicked(over rotation: [UUID: [Assignment]], nights: [WeekNight], settings: DinnerJobSettings,
                           members: [Member], away: [AwayDates], today: CalendarDay) -> [UUID: [Assignment]] {
        let jobs = DinnerJob.allCases.filter(settings.jobs.contains)
        let people = Set(members.filter { $0.status != .removed }.map(\.id))
        var result = rotation
        for night in nights where !night.jobPicks.isEmpty && hasJobs(night, away: away, today: today) {
            let picks = night.jobPicks.filter { jobs.contains($0.key) && people.contains($0.value) }
            guard !picks.isEmpty else { continue }
            let byRotation = Dictionary((rotation[night.id] ?? []).map { ($0.job, $0) }, uniquingKeysWith: { first, _ in first })
            result[night.id] = jobs.compactMap { job in
                picks[job].map { Assignment(job: job, memberID: $0, byHand: true) } ?? byRotation[job]
            }
        }
        return result
    }

    /// A night's jobs with who has them, for a sheet where a planner can change one. Nights ahead only, like the lines.
    static func rows(for night: WeekNight, in assigned: [UUID: [Assignment]], members: [Member], today: CalendarDay) -> [Row] {
        guard night.date >= today else { return [] }
        return (assigned[night.id] ?? []).compactMap { assignment in
            members.first { $0.id == assignment.memberID }.map { Row(job: assignment.job, member: $0, byHand: assignment.byHand) }
        }
    }

    /// Who a planner can hand a job to that night: the people home who eat with the family.
    static func candidates(for night: WeekNight, members: [Member]) -> [Member] {
        members.filter { $0.status != .removed && !$0.eatsSeparately && night.attendance[$0.id] == true }
    }

    /// What a card says: nights ahead only, since a job from last night is nobody's business now.
    static func lines(for night: WeekNight, in assigned: [UUID: [Assignment]], members: [Member],
                      today: CalendarDay) -> [DayCardModel.JobLine] {
        guard night.date >= today else { return [] }
        return (assigned[night.id] ?? []).compactMap { assignment in
            members.first { $0.id == assignment.memberID }.map {
                DayCardModel.JobLine(title: assignment.job.title, firstName: $0.firstName)
            }
        }
    }

    /// A night's picks as the server sends them. A job from a newer app, or an id that isn't one, is left out.
    static func picks(from raw: [String: String]?) -> [DinnerJob: UUID] {
        Dictionary((raw ?? [:]).compactMap { key, value in
            DinnerJob(rawValue: key).flatMap { job in UUID(uuidString: value).map { (job, $0) } }
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Weeks since 1970, whatever device or time zone is asking.
    private static func weekNumber(_ day: CalendarDay) -> Int {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return Int(day.date(in: utc).timeIntervalSince1970 / 86_400) / 7
    }
}
