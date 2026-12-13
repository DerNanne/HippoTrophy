import Foundation

/// How long ago a day was, rather than when it was: standing in the gym, the
/// question is whether this is last session's number or one from a training
/// block that ended long ago, and "3 days ago" answers that without any
/// counting. Past a couple of months the distance stops meaning anything and
/// the date says more, so that is where it hands over.
enum DayAge {
    static func text(of date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)
        ).day ?? 0

        switch days {
        case ..<0: return dateText(for: date)
        case 0: return "today"
        case 1: return "yesterday"
        case 2..<14: return "\(CountFormat.text(days, "day", "days")) ago"
        case 14...62:
            let weeks = days / 7
            return "\(CountFormat.text(weeks, "week", "weeks")) ago"
        default: return dateText(for: date)
        }
    }

    /// Carries the year once the entry is old enough to be from another one.
    private static func dateText(for date: Date) -> String {
        let sameYear = Calendar.current.component(.year, from: date)
            == Calendar.current.component(.year, from: .now)
        return sameYear
            ? date.formatted(.dateTime.day().month(.abbreviated))
            : date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
