import Foundation

/// The templates on the start screen, in their order, and the moves that
/// change it.
///
/// Planned workouts stand first, by their day; behind them the templates kept
/// for good, in the user's own order.
///
/// That order is `templateOrder`, numbered 0, 1, 2 … across the shelf after
/// every move, so it has no gaps and no ties to break. A deleted template
/// keeps its number while it lies in Recently Deleted and stands first among
/// its kind when it is restored, like a new one: what was just picked is what is wanted
/// next.
struct TemplateShelf {
    /// The workouts planned for a day, the earliest first.
    let planned: [WorkoutSession]
    /// The templates kept for good, in the user's order.
    let kept: [WorkoutSession]
    /// All on the shelf, in order.
    var templates: [WorkoutSession] { planned + kept }
    /// In Recently Deleted, the latest first.
    let deleted: [WorkoutSession]

    /// Picks the templates out of `sessions`; workouts are ignored.
    init(_ sessions: [WorkoutSession]) {
        let all = sessions.filter(\.isTemplate)
        let onShelf = all
            .filter { $0.deletedAt == nil }
            // Ties only come from outside the shelf's own moves; the newer
            // template goes first, as it would have.
            .sorted { ($0.templateOrder, $1.date) < ($1.templateOrder, $0.date) }
        kept = onShelf.filter { $0.plannedFor == nil }
        // Two on one day stand as templates would.
        planned = onShelf
            .filter { $0.plannedFor != nil }
            .sorted {
                ($0.plannedFor ?? .distantPast, $0.templateOrder, $1.date) < ($1.plannedFor ?? .distantPast, $1.templateOrder, $0.date)
            }
        deleted = all
            .filter { $0.deletedAt != nil }
            .sorted {
                let first = $0.deletedAt ?? .distantPast, second = $1.deletedAt ?? .distantPast
                if first != second { return first > second }
                // Put there together: by name, so the list keeps still.
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    /// The name a template made from a workout starts with: the workout's,
    /// or a placeholder that asks to be renamed.
    static func name(forTemplateOf workoutName: String) -> String {
        let trimmed = workoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Template" : trimmed
    }

    /// The name of a duplicate, told apart from its original.
    static func duplicateName(of name: String) -> String {
        "\(name) Copy"
    }

    /// What a card lists under the name: the exercises, in their order.
    static func exerciseLine(of template: WorkoutSession) -> String {
        ListFormat.text(template.exercises.sorted { $0.orderIndex < $1.orderIndex }.map(\.name))
    }

    /// The line under a template's name where a workout's says what was
    /// done: here what is planned, every exercise and every set.
    static func summary(of template: WorkoutSession) -> String {
        let exercises = CountFormat.text(template.exercises.count, "exercise", "exercises")
        let sets = CountFormat.text(template.exercises.reduce(0) { $0 + $1.sets.count }, "set", "sets")
        return "\(exercises) • \(sets)"
    }

    /// Puts a template first among its kind: a new one, or one restored.
    func placeFirst(_ template: WorkoutSession) {
        template.deletedAt = nil
        number([template] + templates.filter { $0 !== template })
    }

    /// Puts a new template right behind `original` — where a duplicate is
    /// looked for.
    func place(_ template: WorkoutSession, after original: WorkoutSession) {
        var order = templates.filter { $0 !== template }
        let index = order.firstIndex { $0 === original }.map { $0 + 1 } ?? order.endIndex
        order.insert(template, at: index)
        number(order)
    }

    /// Moves a dragged template to where `target` stands; `target` makes
    /// room in the direction the drag came from. Planned workouts stand by
    /// their day and are not moved.
    func move(_ template: WorkoutSession, to target: WorkoutSession) {
        guard template !== target,
              let from = kept.firstIndex(where: { $0 === template }),
              let to = kept.firstIndex(where: { $0 === target })
        else { return }
        var order = kept
        order.remove(at: from)
        order.insert(template, at: to)
        number(planned + order)
    }

    /// Moves a template to Recently Deleted; the rest close up.
    func delete(_ template: WorkoutSession, at date: Date) {
        delete([template], at: date)
    }

    /// Moves several there at once.
    func delete(_ leaving: [WorkoutSession], at date: Date) {
        for template in leaving {
            template.deletedAt = date
        }
        closeUp(without: leaving)
    }

    /// Moves the planned workouts whose week is over there, each as of the
    /// day it was over rather than of now — see `PlannedWorkouts.expiry`.
    func expire(_ leaving: [WorkoutSession], calendar: Calendar = .current) {
        for template in leaving {
            guard let day = template.plannedFor else { continue }
            template.deletedAt = PlannedWorkouts.expiry(of: day, calendar: calendar)
        }
        closeUp(without: leaving)
    }

    /// Numbers the shelf as if `leaving` were gone.
    func closeUp(without leaving: [WorkoutSession]) {
        number(templates.filter { template in !leaving.contains { $0 === template } })
    }

    /// Restores a template, first among its kind. A planned workout whose day is over
    /// comes back as today's: on its old day it would be gone again at once.
    /// One whose day is still to come keeps it.
    func restore(_ template: WorkoutSession, on date: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: date)
        if let day = template.plannedFor, day < today {
            template.plannedFor = today
        }
        placeFirst(template)
    }

    /// Which way a dragged card moves along the row: one place right (1)
    /// or left (-1) once it is half a place (`stride`) off its own and
    /// there is a place to go, otherwise none (0).
    static func step(offset: CGFloat, stride: CGFloat, index: Int, count: Int) -> Int {
        if offset > stride / 2, index + 1 < count { return 1 }
        if offset < -stride / 2, index > 0 { return -1 }
        return 0
    }

    private func number(_ order: [WorkoutSession]) {
        for (index, template) in order.enumerated() where template.templateOrder != index {
            template.templateOrder = index
        }
    }
}

extension WorkoutSession {
    /// A template of this workout, or of another template: everything `copy`
    /// keeps, under `name`. A copy of a planned workout is one for the same day.
    /// Not inserted, and not on the shelf yet — `TemplateShelf` says where
    /// it stands.
    func templateCopy(named name: String) -> WorkoutSession {
        let template = copy(dated: .now)
        template.name = name
        template.isTemplate = true
        template.plannedFor = isTemplate ? plannedFor : nil
        // The side a workout happened to start with prescribes nothing; an
        // order chosen freely, or another template's side, does.
        if !isTemplate {
            for entry in template.exercises where !entry.hasChosenOrder {
                entry.startSideRawValue = nil
            }
        }
        return template
    }
}
