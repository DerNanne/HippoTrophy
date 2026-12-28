import Foundation
import SwiftData

/// Values in a workout or template that its exercise has no field for. Up to
/// build 38 an import left them behind, under keys that mean something else
/// in the exercise they came to: at the next import 5.2 km were a duration of
/// 0:05.
///
/// Each entry with one is settled without a word. Where every such value has
/// a field of its title and kind that is free in every set, it goes there.
/// Else the whole entry goes to the user's own exercise of that name, which
/// is made if need be and gains the fields it lacks. No filled value is
/// deleted or converted; an empty one goes. In an own exercise, a value whose
/// field only has another title by now is still that field's.
///
/// Two devices that hold the same come to the same: the same exercise, with
/// the same fields under the same keys. That is why with a server it waits
/// for a sync to get through, and the next sync makes one of the two — see
/// `DocumentMerge`.
@MainActor
enum ExtraValues {
    /// Whether there may be any: after the update that brought this, and
    /// whenever an import or a sync brings workouts.
    static func areDue(defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: SettingsKey.extraValuesSettled)
    }

    static func setDue(_ areDue: Bool, defaults: UserDefaults = .standard) {
        defaults.set(!areDue, forKey: SettingsKey.extraValuesSettled)
    }

    /// - Returns: whether anything changed.
    @discardableResult
    static func settleIfDue(in context: ModelContext, defaults: UserDefaults = .standard) throws -> Bool {
        guard areDue(defaults: defaults) else { return false }
        let changed = try settle(in: context)
        if changed { try context.save() }
        setDue(false, defaults: defaults)
        return changed
    }

    /// The caller saves.
    /// - Returns: whether anything changed.
    static func settle(in context: ModelContext) throws -> Bool {
        let shelf = try ExerciseShelf(context)
        // By id, so that every device begins with the same one.
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>()).sorted { $0.id.uuidString < $1.id.uuidString }
        var fields: [UUID: Set<LoggedFields.ID>] = [:]
        var changed = false
        for entry in sessions.flatMap({ $0.exercises.sorted { $0.orderIndex < $1.orderIndex } }) {
            guard let definition = shelf.definition(entry.definitionID) else { continue }
            let known = fields[definition.id] ?? Set(BackupExporter.record(definition).fields.map(LoggedFields.ID.init))
            fields[definition.id] = known
            guard entry.sets.contains(where: { $0.values.contains { !known.contains(LoggedFields.ID($0)) } }) else { continue }
            let own = BackupExporter.record(definition).fields
            let settled = shelf.hang(
                entry, on: definition, from: own, keyRewrite: Dictionary(own.map { ($0.key, $0.key) }, uniquingKeysWith: { first, _ in first }),
                isOwn: !shelf.isCatalogs(definition)
            )
            if let settled { fields[settled.definition.id] = nil }
            changed = true
        }
        return changed
    }
}
