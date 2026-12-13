import Foundation

/// One reading on its way to the iPhone, to be shown while it is fresh. What
/// stays with the workout goes another way, at its end: a reading lost here
/// is no loss.
nonisolated struct LiveHeartRate: Codable, Equatable {
    var beatsPerMinute: Int
    var at: Date

    /// A reading older than this says nothing about now.
    static let staleAfter: TimeInterval = 30

    /// Nil once it is stale. One dated ahead, by a watch whose clock is, is
    /// as good as new but no better.
    func freshUntil(receivedAt now: Date) -> Date? {
        let until = min(at, now).addingTimeInterval(Self.staleAfter)
        return until > now ? until : nil
    }
}

/// How long the watch goes on sending readings after the iPhone asked: every
/// message wakes the app there, so it sends only while somebody looks. An
/// iPhone that was locked or lost just stops asking.
nonisolated struct LiveHeartRateDemand: Equatable {
    private(set) var until: Date?

    static let lasts: TimeInterval = 60
    /// How often the iPhone asks while the heart rate is on its screen: with
    /// readings arriving, and while it waits for the first.
    static let asksAgainAfter: Duration = .seconds(20)
    static let asksAgainWithoutReadingAfter: Duration = .seconds(5)

    mutating func asked(at now: Date) {
        until = now.addingTimeInterval(Self.lasts)
    }

    mutating func ended() {
        until = nil
    }

    func isOpen(at now: Date) -> Bool {
        until.map { now < $0 } ?? false
    }
}
