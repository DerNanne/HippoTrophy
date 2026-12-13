import Foundation
@testable import HippoTrophy

/// Works like Apple Health: of two entries with one identifier it keeps the
/// one with the higher version.
@MainActor
final class FakeHealth: HealthShelf {
    var isOpen = true
    var isLocked = false
    var held: [UUID: StoredHealthEntry] = [:]
    var writes = 0
    private var changed: (() -> Void)?

    struct Locked: Error {}

    func entries(of ids: Set<UUID>) async throws -> [StoredHealthEntry] {
        if isLocked { throw Locked() }
        return held.values.filter { ids.contains($0.workoutID) }
    }

    func save(_ entry: HealthEntry, of id: UUID, version: Int, isMeasured: Bool) async throws {
        writes += 1
        arrive(StoredHealthEntry(workoutID: id, entry: entry, version: version, isMeasured: isMeasured))
    }

    func remove(_ ids: Set<UUID>) async throws {
        ids.forEach { held[$0] = nil }
    }

    func watch(_ changed: @escaping () -> Void) { self.changed = changed }

    func arrive(_ entry: StoredHealthEntry) {
        guard held[entry.workoutID].map({ $0.version < entry.version }) ?? true else { return }
        held[entry.workoutID] = entry
        changed?()
    }
}
