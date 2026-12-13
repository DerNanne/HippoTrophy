import Foundation
import SwiftData

extension TemplateShelf {
    /// Keeps a template of `workout`, under its name, first on the shelf —
    /// what Save offers for a new workout and the history's menu does for
    /// any. Not saved: the caller saves, and says what failed.
    @discardableResult
    static func keepTemplate(of workout: WorkoutSession, in context: ModelContext) -> WorkoutSession {
        let templates = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: WorkoutSession.templates))) ?? []
        let template = workout.templateCopy(named: name(forTemplateOf: workout.name))
        context.insert(template)
        TemplateShelf(templates).placeFirst(template)
        return template
    }

    /// Removes a template for good, past Recently Deleted, the rest closing up
    /// behind it — a planned workout once a workout was saved from it. Not saved: the caller saves.
    static func remove(_ template: WorkoutSession, in context: ModelContext) {
        let templates = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: WorkoutSession.templates))) ?? []
        TemplateShelf(templates).closeUp(without: [template])
        context.delete(template)
    }

    /// Clears away what has had its time: a planned workout not trained within its
    /// week goes to Recently Deleted, and what lay there for `Trash.days`
    /// goes for good. Runs when the shelf shows and right after an import,
    /// which can bring either. Not saved: the caller saves. Whether anything
    /// changed.
    @discardableResult
    static func tidyUp(in context: ModelContext, at date: Date = .now, calendar: Calendar = .current) -> Bool {
        let shelf = TemplateShelf((try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: WorkoutSession.templates))) ?? [])
        let over = shelf.deleted.filter { template in
            template.deletedAt.map { Trash.isOver(since: $0, at: date, calendar: calendar) } ?? false
        }
        let expired = PlannedWorkouts.expired(on: shelf, at: date, calendar: calendar)
        guard !over.isEmpty || !expired.isEmpty else { return false }
        over.forEach(context.delete)
        if !expired.isEmpty {
            shelf.delete(expired, at: date)
        }
        return true
    }
}
