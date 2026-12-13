import Foundation
import Observation
import SwiftData

/// The import from Apple Health while its page is open: reads, keeps what is
/// picked, and carries it out. What goes where is `HealthImportPlan`'s.
@MainActor
@Observable
final class HealthImportModel {
    enum Phase: Equatable {
        case reading
        case ready
        /// So many of the picked workouts are read.
        case importing(done: Int, of: Int)
        case failed(String)
    }

    private(set) var phase = Phase.reading
    private(set) var plan = HealthImportPlan(candidates: [], workouts: [])
    private(set) var picked: Set<UUID> = []
    var filter = HealthImportPlan.Filter.all
    /// What the last import did, until it was read.
    var outcome: HealthImporter.Outcome?

    @ObservationIgnored private let reader: HealthReader

    init(reader: HealthReader? = nil) {
        self.reader = reader ?? AppleHealthReader()
    }

    /// Reads what there is, and forgets what was picked.
    func load(into context: ModelContext, runningID: UUID?) async {
        phase = .reading
        picked = []
        await reader.askToRead()
        do {
            let found = try await reader.workouts()
            plan = HealthImportPlan(candidates: found, workouts: try HealthImporter(context: context).workouts(running: runningID))
            if !plan.filters.contains(filter) { filter = .all }
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: - Picking

    func toggle(_ id: UUID) {
        guard let row = plan.rows.first(where: { $0.id == id }), plan.bringsSomething(row) else { return }
        if picked.remove(id) == nil { picked.insert(id) }
    }

    var isAllPicked: Bool {
        let all = plan.selectable(in: filter)
        return !all.isEmpty && all.isSubset(of: picked)
    }

    /// Of the rows shown; what is picked under another filter stays.
    func toggleAll() {
        if isAllPicked {
            picked.subtract(plan.rows(in: filter).map(\.id))
        } else {
            picked.formUnion(plan.selectable(in: filter))
        }
    }

    /// Says where a workout goes, and that it is wanted.
    func send(_ id: UUID, to destination: HealthImportPlan.Destination) {
        plan.send(id, to: destination)
        picked.remove(id)
        toggle(id)
    }

    // MARK: - Importing

    /// Imports what is picked, all of it or nothing, and reads again: what
    /// was imported is not in the list any more.
    func importPicked(into context: ModelContext, runningID: UUID?) async {
        let batches = plan.batches(of: picked)
        let ids = batches.flatMap(\.candidates).map(\.id)
        guard !ids.isEmpty, phase == .ready else { return }
        var heartRates: [UUID: HeartRate] = [:]
        do {
            for (index, id) in ids.enumerated() {
                phase = .importing(done: index, of: ids.count)
                heartRates[id] = try await reader.heartRate(of: id)
            }
            let done = try HealthImporter(context: context).carryOut(batches, heartRates: heartRates)
            try context.save()
            await load(into: context, runningID: runningID)
            outcome = done
        } catch {
            context.rollback()
            phase = .failed(error.localizedDescription)
        }
    }
}
