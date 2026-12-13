import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// Templates adjusted for one day: what a planned workout is made of, how long an
/// unused one stays, what its badge says, and where it goes.
@MainActor
struct PlannedWorkoutsTests {
    private nonisolated static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private nonisolated static func day(_ month: Int, _ day: Int, hour: Int = 12, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func template(_ name: String, order: Int, plannedFor: Date? = nil) -> WorkoutSession {
        let template = WorkoutSession(name: name)
        template.isTemplate = true
        template.templateOrder = order
        template.plannedFor = plannedFor
        return template
    }

    private func container() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    /// The planned workout plans what the template does, under its name, for the
    /// day it was made on; the template is left as it was.
    @Test func aPlannedWorkoutCopiesItsTemplateForTheDay() throws {
        let context = try container()
        let legs = template("Legs", order: 0)
        context.insert(legs)
        context.insert(ExerciseEntry(name: "Squat", orderIndex: 0, definitionID: UUID(), effortScale: .off, session: legs))

        let planned = PlannedWorkouts.copy(of: legs, on: Self.day(10, 27, hour: 7), calendar: Self.calendar)
        context.insert(planned)
        try context.save()

        #expect(planned.isTemplate)
        #expect(planned.name == "Legs")
        #expect(planned.exercises.map(\.name) == ["Squat"])
        #expect(planned.plannedFor == Self.day(10, 27, hour: 0))
        #expect(legs.plannedFor == nil)
        #expect(planned.id != legs.id)
    }

    /// A duplicate of a planned workout is another planned workout for the same day; a
    /// workout started from one is a workout, and one kept as a template is
    /// kept for good.
    @Test func onlyACopyAsTemplateKeepsTheDay() {
        let day = Self.day(10, 27, hour: 0)
        let planned = template("Legs", order: 0, plannedFor: day)
        #expect(planned.templateCopy(named: "Legs Copy").plannedFor == day)

        let started = planned.copy(dated: .now)
        #expect(started.plannedFor == nil)
        #expect(started.templateCopy(named: "Legs").plannedFor == nil)
    }

    /// An unused planned workout stays a week, its own day counted: made on a
    /// Tuesday, it goes on the Tuesday after. Templates kept for good never
    /// expire, and deleted ones are already away.
    @Test(arguments: [
        (Self.day(10, 20, hour: 23), true),
        (Self.day(10, 21, hour: 0), false),
        (Self.day(10, 27), false)
    ])
    func aPlannedWorkoutExpiresAfterAWeek(plannedFor: Date, expired: Bool) {
        let planned = template("Planned", order: 0, plannedFor: Self.calendar.startOfDay(for: plannedFor))
        let deleted = template("Deleted", order: 0, plannedFor: Self.day(9, 1, hour: 0))
        deleted.deletedAt = Self.day(9, 8)
        let shelf = TemplateShelf([planned, template("Kept", order: 1), deleted])

        let now = Self.day(10, 27, hour: 6)
        #expect(PlannedWorkouts.expired(on: shelf, at: now, calendar: Self.calendar).map(\.name) == (expired ? ["Planned"] : []))
    }

    /// A weekday only within the coming six days: a week from today it would
    /// read as today's.
    @Test func theBadgeSaysWhichDay() {
        let now = Self.day(10, 27, hour: 8) // a Tuesday
        let english = Locale(identifier: "en_US")
        func label(_ day: Date) -> String {
            PlannedWorkouts.label(for: day, now: now, calendar: Self.calendar, locale: english)
        }
        #expect(label(Self.day(10, 27, hour: 0)) == "Today")
        #expect(label(Self.day(10, 28, hour: 0)) == "Tomorrow")
        #expect(label(Self.day(10, 29, hour: 0)) == "Thu")
        #expect(label(Self.day(11, 2, hour: 0)) == "Mon")
        #expect(label(Self.day(11, 3, hour: 0)) == "Nov 3")
        #expect(label(Self.day(10, 26, hour: 0)) == "Yesterday")
        #expect(label(Self.day(10, 25, hour: 0)) == "Oct 25")
        #expect(label(Self.day(12, 30, hour: 0, year: 2025)) == "Dec 30, 2025")
        #expect(PlannedWorkouts.longLabel(for: Self.day(10, 29, hour: 0), now: now, calendar: Self.calendar, locale: english) == "Thu, Oct 29")
        #expect(PlannedWorkouts.longLabel(for: Self.day(10, 28, hour: 0), now: now, calendar: Self.calendar, locale: english) == "Tomorrow")
    }

    /// Planned workouts stand first by their day, wherever they were put;
    /// behind them the templates in the user's order.
    @Test func plannedWorkoutsStandFirstByTheirDay() {
        let sessions = [
            template("A", order: 0), template("Friday", order: 1, plannedFor: Self.day(10, 30, hour: 0)),
            template("B", order: 2), template("Monday", order: 3, plannedFor: Self.day(10, 26, hour: 0)),
            template("Monday too", order: 4, plannedFor: Self.day(10, 26, hour: 0))
        ]
        let shelf = TemplateShelf(sessions)
        #expect(shelf.templates.map(\.name) == ["Monday", "Monday too", "Friday", "A", "B"])
        #expect(shelf.kept.map(\.name) == ["A", "B"])
    }

    /// Only templates are moved, and only among themselves.
    @Test func aPlannedWorkoutIsNotDragged() {
        let sessions = [template("Monday", order: 0, plannedFor: Self.day(10, 26, hour: 0)), template("A", order: 1), template("B", order: 2)]
        TemplateShelf(sessions).move(sessions[0], to: sessions[2])
        TemplateShelf(sessions).move(sessions[2], to: sessions[0])
        #expect(TemplateShelf(sessions).templates.map(\.name) == ["Monday", "A", "B"])
        TemplateShelf(sessions).move(sessions[2], to: sessions[1])
        #expect(TemplateShelf(sessions).templates.map(\.name) == ["Monday", "B", "A"])
        #expect(TemplateShelf(sessions).templates.map(\.templateOrder) == [0, 1, 2])
    }

    /// Cancel in the editor puts the day back as well.
    @Test func cancelPutsTheDayBack() throws {
        let context = try container()
        let planned = template("Legs", order: 0, plannedFor: Self.day(10, 27, hour: 0))
        context.insert(planned)
        let before = WorkoutSnapshot(session: planned)
        planned.plannedFor = nil
        #expect(before.differs(from: planned, workoutName: "Legs", notes: ""))
        before.restore(planned, in: context)
        #expect(planned.plannedFor == Self.day(10, 27, hour: 0))
    }

    /// The planned workouts whose week is over leave together; the rest close up
    /// without a gap.
    @Test func severalLeaveTheShelfAtOnce() {
        let sessions = [template("A", order: 0), template("B", order: 1), template("C", order: 2), template("D", order: 3)]
        TemplateShelf(sessions).delete([sessions[0], sessions[2]], at: Self.day(10, 27))
        let shelf = TemplateShelf(sessions)
        #expect(shelf.templates.map(\.name) == ["B", "D"])
        #expect(shelf.templates.map(\.templateOrder) == [0, 1])
        #expect(shelf.deleted.map(\.name) == ["A", "C"])
    }

    /// Restored after its day, a planned workout is today's, or it would be gone
    /// again at once; a template kept for good comes back as it was.
    @Test func aRestoredPlannedWorkoutIsTodays() {
        let planned = template("Planned", order: 0, plannedFor: Self.day(9, 1, hour: 0))
        let kept = template("Kept", order: 0)
        planned.deletedAt = Self.day(9, 8)
        kept.deletedAt = Self.day(9, 8)
        let sessions = [planned, kept, template("A", order: 0)]

        TemplateShelf(sessions).restore(planned, on: Self.day(10, 27, hour: 9), calendar: Self.calendar)
        TemplateShelf(sessions).restore(kept, on: Self.day(10, 27, hour: 9), calendar: Self.calendar)

        #expect(planned.plannedFor == Self.day(10, 27, hour: 0))
        #expect(kept.plannedFor == nil)
        #expect(TemplateShelf(sessions).templates.map(\.name) == ["Planned", "Kept", "A"])
    }

    /// One whose day is still to come, deleted by mistake, keeps it.
    @Test func aRestoredPlannedWorkoutKeepsADayStillToCome() {
        let planned = template("Planned", order: 0, plannedFor: Self.day(10, 30, hour: 0))
        planned.deletedAt = Self.day(10, 27, hour: 8)
        TemplateShelf([planned]).restore(planned, on: Self.day(10, 27, hour: 9), calendar: Self.calendar)
        #expect(planned.plannedFor == Self.day(10, 30, hour: 0))
        #expect(planned.deletedAt == nil)
    }

    /// A planned workout trained is gone for good, and the shelf closes up behind it.
    @Test func aPlannedWorkoutRemovedLeavesNoGap() throws {
        let context = try container()
        let sessions = [template("A", order: 0), template("Planned", order: 1, plannedFor: Self.day(10, 27, hour: 0)), template("B", order: 2)]
        sessions.forEach(context.insert)
        try context.save()

        TemplateShelf.remove(sessions[1], in: context)
        try context.save()

        let left = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: WorkoutSession.templates))
        #expect(TemplateShelf(left).templates.map(\.name) == ["A", "B"])
        #expect(TemplateShelf(left).templates.map(\.templateOrder) == [0, 1])
        #expect(TemplateShelf(left).deleted.isEmpty)
    }

    /// What runs when the shelf shows and after an import: a planned workout whose
    /// week is over goes to the trash, the rest close up, a template kept for
    /// good and this week's planned workout stay.
    @Test func anExpiredPlannedWorkoutGoesToTheTrash() throws {
        let context = try container()
        let sessions = [
            template("Old", order: 0, plannedFor: Self.day(10, 3, hour: 0)),
            template("Kept", order: 1),
            template("Fresh", order: 2, plannedFor: Self.day(11, 5, hour: 0))
        ]
        sessions.forEach(context.insert)
        try context.save()

        let changed = TemplateShelf.tidyUp(in: context, at: Self.day(11, 7), calendar: Self.calendar)

        let left = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: WorkoutSession.templates))
        #expect(changed)
        #expect(TemplateShelf(left).templates.map(\.name) == ["Fresh", "Kept"])
        #expect(TemplateShelf(left).templates.map(\.templateOrder) == [0, 1])
        #expect(TemplateShelf(left).deleted.map(\.name) == ["Old"])
        #expect(sessions[0].deletedAt == Self.day(11, 7))
    }

    /// 90 days in the trash, and it is gone for good — a template as well as
    /// a planned workout.
    @Test func whatLayLongEnoughInTheTrashIsGone() throws {
        let context = try container()
        let sessions = [
            template("Over", order: 0), template("Planned over", order: 0, plannedFor: Self.day(6, 1, hour: 0)),
            template("Last day", order: 0), template("Kept", order: 0)
        ]
        sessions[0].deletedAt = Self.day(7, 1)
        sessions[1].deletedAt = Self.day(7, 1)
        sessions[2].deletedAt = Self.day(7, 2)
        sessions.forEach(context.insert)
        try context.save()

        #expect(TemplateShelf.tidyUp(in: context, at: Self.day(9, 29), calendar: Self.calendar))
        try context.save()

        let left = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: WorkoutSession.templates))
        #expect(Set(left.map(\.name)) == ["Last day", "Kept"])
    }

    /// Nothing to clear away, nothing changes — and the caller has nothing
    /// to save.
    @Test func withNothingOverNothingGoes() throws {
        let context = try container()
        context.insert(template("Fresh", order: 0, plannedFor: Self.day(11, 5, hour: 0)))
        let deleted = template("Deleted", order: 0, plannedFor: Self.day(9, 5, hour: 0))
        deleted.deletedAt = Self.day(11, 1)
        context.insert(deleted)
        try context.save()

        #expect(!TemplateShelf.tidyUp(in: context, at: Self.day(11, 7), calendar: Self.calendar))
        #expect(try context.fetch(FetchDescriptor<WorkoutSession>(predicate: WorkoutSession.templates)).count == 2)
    }
}
