import Foundation
import Testing
@testable import HippoTrophy

/// How long something deleted can be restored, counted in days of the
/// calendar: deleted late in the evening, it has one day less in the morning.
struct TrashTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private static func day(_ month: Int, _ day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    @Test(arguments: [
        (Self.day(3, 1, hour: 23), 90, false),
        (Self.day(3, 2, hour: 1), 89, false),
        (Self.day(5, 29, hour: 23), 1, false),
        (Self.day(5, 30, hour: 1), 0, true),
        (Self.day(12, 1, hour: 1), 0, true),
        // The clock set back since.
        (Self.day(2, 1, hour: 1), 90, false)
    ])
    func countsDownByTheDay(now: Date, left: Int, over: Bool) {
        let deletedAt = Self.day(3, 1, hour: 22)
        #expect(Trash.daysLeft(since: deletedAt, at: now, calendar: Self.calendar) == left)
        #expect(Trash.isOver(since: deletedAt, at: now, calendar: Self.calendar) == over)
    }

    @Test func saysHowManyDaysAreLeft() {
        #expect(Trash.text(daysLeft: 90) == "90 days left")
        #expect(Trash.text(daysLeft: 1) == "1 day left")
    }
}
