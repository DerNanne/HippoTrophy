import Foundation

/// How long something deleted lies in Recently Deleted before it goes for
/// good: the same for whatever has a `deletedAt`, which so far is a template.
nonisolated enum Trash {
    /// How many days it can be restored.
    static let days = 90

    /// How many days are left for something deleted at `deletedAt`, counted in
    /// calendar days: all of them on the day itself, none once it is to go.
    static func daysLeft(since deletedAt: Date, at now: Date = .now, calendar: Calendar = .current) -> Int {
        let gone = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: deletedAt), to: calendar.startOfDay(for: now)
        ).day ?? 0
        return min(days, max(0, days - gone))
    }

    /// Whether its time there is over.
    static func isOver(since deletedAt: Date, at now: Date = .now, calendar: Calendar = .current) -> Bool {
        daysLeft(since: deletedAt, at: now, calendar: calendar) == 0
    }

    /// `90 days left`, `1 day left`.
    static func text(daysLeft: Int) -> String {
        "\(CountFormat.text(daysLeft, "day", "days")) left"
    }
}
