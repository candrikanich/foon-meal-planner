import Foundation

/// When a tonight poll closes (docs/spec.md → Tonight poll, #411). The server holds the same bounds in `start_tonight_poll`;
/// this keeps the sheet from offering what it would refuse.
enum PollClosing {
    enum Choice: Hashable, Sendable {
        case minutes(Int)
        case at(Date)
    }

    static let presets = [30, 60, 120]
    static let defaultMinutes = 30
    static let minimumLead: TimeInterval = 10 * 60
    /// The trip to the server takes a moment, so the earliest time offered is a little past the minimum.
    private static let cushion: TimeInterval = 30

    static func earliest(now: Date) -> Date {
        let soonest = now.addingTimeInterval(minimumLead + cushion).timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (soonest / 60).rounded(.up) * 60)
    }

    /// Dinner time, unless dinner's too close or gone: someone starting a poll then still gets the minimum to vote in.
    static func latest(now: Date, dinner: Date) -> Date {
        max(dinner, earliest(now: now))
    }

    static func presets(now: Date, dinner: Date) -> [Int] {
        presets.filter { now.addingTimeInterval(Double($0) * 60) <= latest(now: now, dinner: dinner) }
    }

    /// Today's 30 minutes while dinner's at least that far off; otherwise as late as it can go.
    static func defaultChoice(now: Date, dinner: Date) -> Choice {
        settled(.minutes(defaultMinutes), now: now, dinner: dinner)
    }

    /// What was picked, held to the bounds as of now: the sheet may have sat open while dinner came closer.
    static func settled(_ choice: Choice, now: Date, dinner: Date) -> Choice {
        let (earliest, latest) = (earliest(now: now), latest(now: now, dinner: dinner))
        switch choice {
        case .minutes(let count):
            let time = now.addingTimeInterval(Double(count) * 60)
            return time >= earliest && time <= latest ? choice : .at(min(max(time, earliest), latest))
        case .at(let time):
            return .at(min(max(time, earliest), latest))
        }
    }

    static func closes(_ choice: Choice, now: Date) -> Date {
        switch choice {
        case .minutes(let count): now.addingTimeInterval(Double(count) * 60)
        case .at(let time): time
        }
    }
}
