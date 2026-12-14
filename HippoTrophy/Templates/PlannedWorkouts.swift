import Foundation

/// A planned workout is a template for one day, marked by `plannedFor`:
/// mostly a copy of a template, changed for a single workout while the
/// template stays as it is. It goes once a workout is saved from it; one not
/// trained stays a week and then goes to Recently Deleted — see
/// `TemplateShelf.tidyUp`.
enum PlannedWorkouts {
    /// How many days one not trained stays on the shelf, its own day
    /// included.
    static let daysOnShelf = 7

    /// A copy of `template` for the day of `date`: everything it plans,
    /// under its name. Not inserted, and not on the shelf yet.
    static func copy(of template: WorkoutSession, on date: Date, calendar: Calendar = .current) -> WorkoutSession {
        let planned = template.templateCopy(named: template.name)
        planned.plannedFor = calendar.startOfDay(for: date)
        return planned
    }

    /// Those on the shelf whose week is over on `date`.
    static func expired(on shelf: TemplateShelf, at date: Date, calendar: Calendar = .current) -> [WorkoutSession] {
        shelf.planned.filter { template in
            guard let day = template.plannedFor else { return false }
            return -days(until: day, from: date, calendar: calendar) >= daysOnShelf
        }
    }

    /// When one planned for `day` and never trained went to Recently Deleted:
    /// noon UTC on the first day its week is over. That is a fixed moment,
    /// not the one the shelf happened to be tidied up at, so that two devices
    /// clearing away the same planned workout write the same. Noon UTC,
    /// because it is that same day in nearly every time zone.
    static func expiry(of day: Date, calendar: Calendar = .current) -> Date {
        // The day as the date it is called where the calendar is at home,
        // whatever years and months that calendar counts in.
        var home = Calendar(identifier: .gregorian)
        home.timeZone = calendar.timeZone
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        var parts = home.dateComponents([.year, .month, .day], from: day)
        parts.hour = 12
        guard let noon = utc.date(from: parts) else { return day }
        return utc.date(byAdding: .day, value: daysOnShelf, to: noon) ?? noon
    }

    /// What the badge says: Today, Tomorrow, Yesterday, a weekday within the
    /// coming week, or else the date. Not the weekday a week from today: that
    /// one reads as today's.
    static func label(for day: Date, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch days(until: day, from: now, calendar: calendar) {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...6: return day.formatted(style(calendar, locale).weekday(.abbreviated))
        default:
            let date = style(calendar, locale).month(.abbreviated).day()
            // The year only once it is not this one.
            return day.formatted(calendar.isDate(day, equalTo: now, toGranularity: .year) ? date : date.year())
        }
    }

    /// The same where there is room: `Wed, Dec 16`.
    static func longLabel(for day: Date, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch days(until: day, from: now, calendar: calendar) {
        case -1...1: label(for: day, now: now, calendar: calendar, locale: locale)
        default: day.formatted(style(calendar, locale).weekday(.abbreviated).month(.abbreviated).day())
        }
    }

    /// In days of the calendar, negative once it is over.
    private static func days(until day: Date, from now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day ?? 0
    }

    private static func style(_ calendar: Calendar, _ locale: Locale) -> Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
}

extension WorkoutSession {
    /// A template for one day, rather than one kept for good.
    var isPlanned: Bool { isTemplate && plannedFor != nil }

    /// What it is called over its page and its editor.
    var kindName: String {
        isPlanned ? "Planned Workout" : isTemplate ? "Template" : "Workout"
    }
}
