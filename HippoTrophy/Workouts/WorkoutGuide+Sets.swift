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

    /// The fields of a set the keyboard can type into, in order. A duration
    /// is picked on wheels, not typed, so the keyboard passes it.
    static func typedFields(of set: SetEntry) -> [FieldValue] {
        set.sortedValues.filter { $0.type != .time }
    }
}
