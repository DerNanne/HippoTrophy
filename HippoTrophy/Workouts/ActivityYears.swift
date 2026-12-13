import CoreGraphics
import Foundation

/// One calendar year of the full-screen activity graph: a column a week, a row
/// a weekday. The first and the last column hold only the days of this year;
/// the places of the others stay nil.
struct ActivityYear: Identifiable, Equatable {
    struct Week: Identifiable, Equatable {
        let start: Date
        /// Seven places, from the calendar's first weekday on.
        let days: [ActivityDay?]
        /// Set on the week the first of a month falls into.
        let monthLabel: String?

        var id: Date { start }
    }

    let year: Int
    let weeks: [Week]

    var id: Int { year }

    var days: [ActivityDay] { weeks.flatMap { $0.days.compactMap(\.self) } }

    /// `212 sets on 48 days`, what stands beside the year. Days trained
    /// without any sets known count as days all the same.
    var summary: String {
        let trained = days.filter { $0.setCount > 0 || $0.bareWorkouts > 0 }
        guard !trained.isEmpty else { return "nothing logged" }
        let dayText = CountFormat.text(trained.count, "day", "days")
        let sets = trained.reduce(0) { $0 + $1.setCount }
        return sets == 0 ? dayText : "\(CountFormat.text(sets, "set", "sets")) on \(dayText)"
    }

    /// The column today is in, nil for a year that is over.
    var currentWeekIndex: Int? {
        weeks.firstIndex { week in week.days.contains { $0?.isToday == true } }
    }
}

/// The calendar years of one category, newest first, shaded on one scale: the
/// busiest day of all of them, so that the years can be compared.
struct ActivityYears: Equatable {
    let years: [ActivityYear]
    let maxCount: Int

    /// - Parameters:
    ///   - activity: what each workout is worth, as for `ActivityGrid`.
    ///   - earliest: the first workout there is, of any category, so every
    ///     category shows the same years.
    init(
        activity: [(date: Date, count: Int)],
        since earliest: Date?,
        now: Date = .now,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) {
        let tally = ActivityTally(activity, now: now, calendar: calendar)
        let thisYear = calendar.component(.year, from: now)
        let firstYear = min(earliest.map { calendar.component(.year, from: $0) } ?? thisYear, thisYear)

        let monthFormatter = DateFormatter()
        monthFormatter.calendar = calendar
        monthFormatter.timeZone = calendar.timeZone
        monthFormatter.locale = locale
        monthFormatter.setLocalizedDateFormatFromTemplate("MMM")

        years = (firstYear...thisYear).reversed().map { year in
            ActivityYear(year: year, weeks: Self.weeks(of: year, tally: tally, calendar: calendar, months: monthFormatter))
        }
        maxCount = years.flatMap(\.days).map(\.setCount).max() ?? 0
    }

    private static func weeks(
        of year: Int,
        tally: ActivityTally,
        calendar: Calendar,
        months: DateFormatter
    ) -> [ActivityYear.Week] {
        guard let newYear = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let nextNewYear = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)),
              var weekStart = calendar.dateInterval(of: .weekOfYear, for: newYear)?.start
        else { return [] }

        var weeks: [ActivityYear.Week] = []
        while weekStart < nextNewYear {
            let days = (0..<7).map { offset -> ActivityDay? in
                guard let date = calendar.date(byAdding: .day, value: offset, to: weekStart) else { return nil }
                let day = calendar.startOfDay(for: date)
                return day >= newYear && day < nextNewYear ? tally.day(day) : nil
            }
            let first = days.lazy.compactMap(\.self).first { calendar.component(.day, from: $0.date) == 1 }
            weeks.append(ActivityYear.Week(
                start: weekStart,
                days: days,
                monthLabel: first.map { months.string(from: $0.date) }
            ))
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: weekStart) else { break }
            weekStart = next
        }
        return weeks
    }

    /// How many columns the widest year takes: 53, seldom 54.
    var columnCount: Int { years.map(\.weeks.count).max() ?? 0 }

    /// The day as the years have it now — see `ActivityGrid.day(on:)`.
    func day(on date: Date) -> ActivityDay? {
        years.lazy.flatMap(\.days).first { $0.date == date }
    }

    func level(of day: ActivityDay) -> Int { day.level(highestCount: maxCount) }
}

/// Where the full-screen graph puts its cells: a whole year across the screen
/// lying down, larger cells and scrolling sideways held upright.
struct ActivityYearsLayout: Equatable {
    /// A cell with the gap to the next one.
    let pitch: CGFloat
    let scrollsSideways: Bool

    private static var uprightPitch: CGFloat { 19 }
    private static var gapShare: CGFloat { 0.18 }

    /// - Parameters:
    ///   - size: the room there is, weekday names and all.
    ///   - gridWidth: what is left of its width for the cells.
    init(size: CGSize, gridWidth: CGFloat, columns: Int) {
        if size.width > size.height, columns > 0 {
            pitch = max(gridWidth / CGFloat(columns), 1)
            scrollsSideways = false
        } else {
            pitch = Self.uprightPitch
            scrollsSideways = true
        }
    }

    var gap: CGFloat { pitch * Self.gapShare }
    var cellSize: CGFloat { pitch - gap }
    var gridHeight: CGFloat { pitch * 7 - gap }

    func width(columns: Int) -> CGFloat { pitch * CGFloat(columns) }

    func cell(week: Int, weekday: Int) -> CGRect {
        CGRect(x: CGFloat(week) * pitch, y: CGFloat(weekday) * pitch, width: cellSize, height: cellSize)
    }

    /// The day a tap means. The gap belongs to the cell before it, so a small
    /// cell leaves nowhere to miss.
    func day(at point: CGPoint, in year: ActivityYear) -> ActivityDay? {
        guard point.x >= 0, point.y >= 0 else { return nil }
        let week = Int(point.x / pitch)
        let weekday = Int(point.y / pitch)
        guard year.weeks.indices.contains(week), weekday < 7 else { return nil }
        return year.weeks[week].days[weekday]
    }

    /// How far to scroll `columns` columns, `content` wide, so that `week` is
    /// the last but one in sight, never past either end. From the width the
    /// scroll view has rather than from a layout, which may be a turn behind.
    static func offset(showing week: Int, columns: Int, content: CGFloat, viewport: CGFloat) -> CGFloat {
        guard columns > 0 else { return 0 }
        let end = max(content - viewport, 0)
        return min(max(CGFloat(week + 2) * content / CGFloat(columns) - viewport, 0), end)
    }
}
