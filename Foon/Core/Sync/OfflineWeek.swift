import Foundation

/// The week as the last pull left it, for This Week when the server can't be read (#419).
struct OfflineWeek: Equatable, Sendable {
    let week: Week
    /// When the pull that wrote it arrived. Nil for a store from before the time was kept.
    let pulledAt: Date?
}

extension CalendarDay {
    init?(isoString: String) {
        let parts = isoString.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }
}

extension CachedNight {
    var weekNight: WeekNight? {
        guard let day = CalendarDay(isoString: date) else { return nil }
        return WeekNight(
            id: id, date: day, effort: effort, dinnerTime: dinnerTime, mealID: mealID, mealName: mealName, quickPick: quickPick,
            locked: locked,
            attendance: Dictionary(attendance.map { ($0.memberID, $0.expected) }, uniquingKeysWith: { first, _ in first }),
            checkedIn: Set(attendance.filter(\.checkedIn).map(\.memberID)),
            reason: reason, leftoversFrom: leftoversFrom, stashItemID: stashItemID, note: note,
            jobPicks: DinnerJobs.picks(from: Dictionary(jobPicks.map { ($0.job, $0.memberID.uuidString) },
                                                        uniquingKeysWith: { first, _ in first }))
        )
    }
}

extension CachedPlan {
    func offlineWeek(nights cached: [CachedNight]) -> OfflineWeek? {
        guard let start = CalendarDay(isoString: weekStart) else { return nil }
        let nights = cached.filter { $0.planID == id }.compactMap(\.weekNight).sorted { $0.date < $1.date }
        return OfflineWeek(week: Week(planID: id, start: start, approvedAt: approvedAt, nights: nights, listStale: listStale),
                           pulledAt: pulledAt)
    }
}
