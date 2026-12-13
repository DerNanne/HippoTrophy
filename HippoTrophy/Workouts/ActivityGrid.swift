import Foundation

/// One day in the grid. `setCount` is the sum of that day's workouts, each
/// counted as `WorkoutSession.setCount` counts it.
struct ActivityDay: Identifiable, Equatable {
    let date: Date
    let setCount: Int
    /// The workouts of the day nobody knows any sets of — see
    /// `WorkoutSession.isBareStrengthTraining`.
    var bareWorkouts = 0
    let isToday: Bool
    let isFuture: Bool

    var id: Date { date }

    /// `12 sets`, or for a day with no sets to count what there was.
    var text: String {
        setCount == 0 && bareWorkouts > 0
            ? CountFormat.text(bareWorkouts, "workout", "workouts")
            : CountFormat.text(setCount, "set", "sets")
    }

    /// Shaded against `highestCount`, the busiest day beside it; the lightest
    /// shade for a day trained without any sets known.
    func level(highestCount: Int) -> Int {
        max(QuartileLevel.level(setCount, highestCount: highestCount), bareWorkouts > 0 ? 1 : 0)
    }
}

/// The workouts added up by day, for whichever grid lays the days out.
/// One worth nothing was trained without anybody knowing the sets.
struct ActivityTally {
    private var counts: [Date: Int] = [:]
    private var bare: [Date: Int] = [:]
    private let today: Date

    init(_ activity: [(date: Date, count: Int)], now: Date, calendar: Calendar) {
        today = calendar.startOfDay(for: now)
        for workout in activity {
            let day = calendar.startOfDay(for: workout.date)
            if workout.count == 0 { bare[day, default: 0] += 1 }
            counts[day, default: 0] += workout.count
        }
    }

    /// `date` is the start of a day.
    func day(_ date: Date) -> ActivityDay {
        ActivityDay(
            date: date,
            setCount: counts[date] ?? 0,
            bareWorkouts: bare[date] ?? 0,
            isToday: date == today,
            isFuture: date > today
        )
    }
}

struct ActivityWeek: Identifiable {
    let start: Date
    let days: [ActivityDay]
    /// Set on the first week that falls into a new month, unless that would
    /// crowd the previous label.
    let monthLabel: String?

    var id: Date { start }
}

/// Buckets the workout history into weeks of days, and holds the busiest day so
/// the shading can be relative to how much this person actually trains.
struct ActivityGrid {
    let weeks: [ActivityWeek]
    let maxCount: Int

    /// Reads what each workout is worth — see `WorkoutSession.setCount`.
    init(
        sessions: [WorkoutSession],
        weeks weekCount: Int,
        now: Date = .now,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) {
        self.init(
            activity: sessions.map { (date: $0.date, count: $0.setCount) },
            weeks: weekCount,
            now: now,
            calendar: calendar,
            locale: locale
        )
    }

    /// - Parameters:
    ///   - activity: what each workout is worth, by when it happened. Workouts
    ///     on the same day add up; one worth nothing was trained without
    ///     anybody knowing the sets.
    ///   - weekCount: columns, the last one being the week of `now`, starting
    ///     on the calendar's first weekday.
    init(
        activity: [(date: Date, count: Int)],
        weeks weekCount: Int,
        now: Date,
        calendar: Calendar,
        locale: Locale
    ) {
        let today = calendar.startOfDay(for: now)
        let tally = ActivityTally(activity, now: now, calendar: calendar)

        guard let thisWeekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start,
              let firstWeekStart = calendar.date(
                  byAdding: .weekOfYear,
                  value: -(weekCount - 1),
                  to: thisWeekStart
              )
        else {
            self.weeks = []
            self.maxCount = 0
            return
        }

        let monthFormatter = DateFormatter()
        monthFormatter.calendar = calendar
        monthFormatter.timeZone = calendar.timeZone
        monthFormatter.locale = locale
        monthFormatter.setLocalizedDateFormatFromTemplate("MMM")

        var builtWeeks: [ActivityWeek] = []
        var highest = 0
        var lastLabelledMonth: Int?
        var weeksSinceLabel = Int.max

        for weekIndex in 0..<weekCount {
            guard let weekStart = calendar.date(
                byAdding: .weekOfYear,
                value: weekIndex,
                to: firstWeekStart
            ) else { continue }

            var days: [ActivityDay] = []
            for dayIndex in 0..<7 {
                guard let date = calendar.date(byAdding: .day, value: dayIndex, to: weekStart) else { continue }
                let day = tally.day(calendar.startOfDay(for: date))
                highest = max(highest, day.setCount)
                days.append(day)
            }

            // Label the week the month changes in, keeping three columns of air
            // so two labels never overlap.
            let month = calendar.component(.month, from: weekStart)
            var label: String?
            if month != lastLabelledMonth, weeksSinceLabel >= 3 {
                label = monthFormatter.string(from: weekStart)
                lastLabelledMonth = month
                weeksSinceLabel = 0
            } else {
                // A month whose first week comes too soon after the previous
                // label keeps its turn; it gets labelled a column later.
                weeksSinceLabel = weeksSinceLabel == .max ? .max : weeksSinceLabel + 1
            }

            builtWeeks.append(ActivityWeek(start: weekStart, days: days, monthLabel: label))
        }

        self.weeks = builtWeeks
        self.maxCount = highest
    }

    /// The day whose `date` is `date`, as this grid has it, or nil once the
    /// grid no longer reaches it. A selection holds on to the date rather than
    /// the day, so a count that changed since it was tapped is read fresh.
    func day(on date: Date) -> ActivityDay? {
        weeks.lazy.flatMap(\.days).first { $0.date == date }
    }

    /// Shaded against the busiest day in the grid — see `QuartileLevel`.
    func level(for count: Int) -> Int {
        QuartileLevel.level(count, highestCount: maxCount)
    }

    func level(of day: ActivityDay) -> Int { day.level(highestCount: maxCount) }
}
