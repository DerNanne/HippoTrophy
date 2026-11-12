import Foundation
import Observation

/// The sets with one side ticked off, for the whole app: the editor can be
/// left while a workout goes on, and comes back to them. Only a step on the
/// way to `SetEntry.isDone`, so it stays out of the store and a backup; a quit
/// app starts those sets over.
@MainActor
@Observable
final class OneSideTicks {
    static let shared = OneSideTicks()

    private var setIDs: Set<UUID> = []

    func contains(_ setID: UUID) -> Bool {
        setIDs.contains(setID)
    }

    func set(_ setID: UUID, oneSideDone: Bool) {
        if oneSideDone {
            setIDs.insert(setID)
        } else {
            setIDs.remove(setID)
        }
    }

    func removeAll() {
        setIDs.removeAll()
    }
}
