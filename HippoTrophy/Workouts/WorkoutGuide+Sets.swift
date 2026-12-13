import Foundation

/// The guide's questions that read the store; the rest of it is shared with
/// the watch.
extension WorkoutGuide {
    /// Every set of the workout in the order it is trained.
    static func order(of exercises: [ExerciseEntry]) -> [SetEntry] {
        let sorted = exercises.sorted { $0.orderIndex < $1.orderIndex }
        return ExerciseGrouping.groups(sorted).flatMap { group in
            SupersetPair(group)?.orderedSets ?? group.flatMap { $0.setsInOrder() }
        }
    }

    /// The set that comes once `set` is done: the one the guide goes on to,
    /// among `order`. Nil when it is not there or nothing is left to do.
    static func set(after set: SetEntry, in order: [SetEntry]) -> SetEntry? {
        guard let index = order.firstIndex(where: { $0.id == set.id }),
              let next = next(after: index, done: order.map(\.isDone))
        else { return nil }
        return order[next]
    }

    /// The fields of a set the keyboard can type into, in order. A duration
    /// is picked on wheels, not typed, so the keyboard passes it.
    static func typedFields(of set: SetEntry) -> [FieldValue] {
        set.sortedValues.filter { $0.type != .time }
    }
}
