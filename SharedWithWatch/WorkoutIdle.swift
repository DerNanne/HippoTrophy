import Foundation

/// A workout nobody does anything in any more: when to ask about it, and when
/// it is over without an answer. The same on both devices. Cardio can go an
/// hour and more without a tick, so neither is in a hurry.
nonisolated enum WorkoutIdle {
    static let asksAfter: TimeInterval = 60 * 60
    static let endsAfter: TimeInterval = 2 * 60 * 60

    enum Verdict: Equatable {
        case active
        /// Ask whether it goes on.
        case ask
        /// Nobody answered: it ended with its last set.
        case end
    }

    static func verdict(idleSince: Date, at now: Date) -> Verdict {
        switch now.timeIntervalSince(idleSince) {
        case endsAfter...: return .end
        case asksAfter...: return .ask
        default: return .active
        }
    }

    /// When the verdict changes next, nil once it is over.
    static func nextChange(idleSince: Date, after now: Date) -> Date? {
        [asksAfter, endsAfter].map { idleSince.addingTimeInterval($0) }.first { $0 > now }
    }

    /// When a forgotten workout was over: with its last set. With sets done
    /// but no time on any — they were ticked before ticks kept one — with the
    /// last thing that happened. Nil with nothing done: then there is nothing
    /// to finish, and it stays open.
    static func end(lastDoneAt: Date?, anyDone: Bool, idleSince: Date) -> Date? {
        lastDoneAt ?? (anyDone ? idleSince : nil)
    }
}
