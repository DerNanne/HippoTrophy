import Foundation

nonisolated extension SyncNotice {
    struct Undo: Equatable {
        /// What the store is to say.
        var target: SyncDocument
        /// The records that get back what they were before, as far as what
        /// they point at is there.
        var undone: Set<SyncRecord> = []
        /// Those of them that only went along with another.
        var along: Set<SyncRecord> = []
        /// Those that were changed here since, and stay.
        var overtaken: Set<SyncRecord> = []
        /// Those of the notice nobody had changed here until now.
        var untouched: Set<SyncRecord> = []
        /// What was undone, as the store had it until now.
        var givenUp = SyncAnchor.Versions()
        /// The one item it was about; nil for all that came.
        var item: SyncRecord?
    }

    /// Puts back what was there before, as if the user had done it by hand.
    /// What was changed here since stays.
    /// - Parameters:
    ///   - item: one alone, or nil for all that came from other devices.
    ///   - evenIfChanged: whether the item goes back all the same.
    ///   - store: how the store reads, with where ids went.
    func undoing(_ item: SyncRecord?, evenIfChanged: Bool = false, in store: SyncDocument) throws -> Undo {
        var undo = Undo(target: store, item: item)
        undo.untouched = stands.records.filter { isUntouched($0, in: store) }
        var wanted = store
        func putBack(_ record: SyncRecord) {
            wanted.take(record, from: other.document)
            undo.givenUp.note(record, from: store)
            undo.undone.insert(record)
        }
        for record in records(of: item) {
            if evenIfChanged || undo.untouched.contains(record) {
                putBack(record)
            } else {
                undo.overtaken.insert(record)
            }
        }
        // With a gym, a machine or an exercise what pointed at it: all of a
        // record that only followed, and the link alone of any other.
        let causes = undo.undone
        for record in stands.records.subtracting(causes) {
            if remarks[record] == .follows, undo.untouched.contains(record) {
                let follows = record == .templateOrder
                    ? causes.contains { $0.kind == .templates }
                    : !other.document.references(of: record).isDisjoint(with: causes)
                guard follows else { continue }
                putBack(record)
                undo.along.insert(record)
            } else if !isOurs(record) {
                wanted.relink(record, to: causes, from: other.document, lostIn: stands.document)
            }
        }
        wanted.nameEntries(of: undo.undone, by: exerciseNames)
        // As a merge with nobody on the other side: what it points at may be
        // gone by now, or under another id, and its name taken.
        undo.target = try DocumentMerge.merge(base: store, own: wanted, server: store).result
        return undo
    }

    /// What an item is made of: a workout with what was measured over it, as
    /// far as it is the same side that stands.
    private func records(of item: SyncRecord?) -> Set<SyncRecord> {
        guard let item else {
            let came = Set(items.filter(\.cameHere).map(\.id))
            return stands.records.filter { came.contains(Self.shown($0)) && remarks[$0] != .follows && !isOurs($0) }
        }
        let leads = stands.records.contains(item) ? item : SyncRecord(.measurements, item.id)
        return stands.records.filter { Self.shown($0) == item && remarks[$0] != .follows && isOurs($0) == isOurs(leads) }
    }

    /// Whether this device's version of it stood against another.
    private func isOurs(_ record: SyncRecord) -> Bool {
        remarks[record] == .clashed(stands: .own)
    }

    /// Whether it is as the runs left it. For a template, going from Recently
    /// Deleted for good is no change.
    private func isUntouched(_ record: SyncRecord, in store: SyncDocument) -> Bool {
        store.isSame(record, in: stands.document)
            || (record.kind == .templates && !isOnShelf(record, in: store) && !isOnShelf(record, in: stands.document))
    }
}

nonisolated private extension SyncDocument {
    /// Has the entries of some records say what their exercise was called,
    /// where it is not there to say it.
    mutating func nameEntries(of records: Set<SyncRecord>, by names: [SyncID: String]) {
        func named(_ entry: Entry) -> Entry {
            guard entry.name == nil, case .own(let id) = entry.exercise, exercises[id] == nil else { return entry }
            var entry = entry
            entry.name = names[id]
            return entry
        }
        for record in records {
            guard let id = SyncID(record.id) else { continue }
            switch record.kind {
            case .workouts: if let entries = workouts[id]?.exercises { workouts[id]?.exercises = entries.map(named) }
            case .templates: if let entries = templates[id]?.exercises { templates[id]?.exercises = entries.map(named) }
            case .exercises, .machines, .gyms, .measurements, .catalogSettings, .templateOrder: break
            }
        }
    }

    /// Points a record at the gym and the machines again that are back,
    /// where it lost them with their going and has no others by now. All else
    /// of it stays.
    /// - Parameters:
    ///   - before: where it had them.
    ///   - after: where it had lost them.
    mutating func relink(_ record: SyncRecord, to back: Set<SyncRecord>, from before: SyncDocument, lostIn after: SyncDocument) {
        guard let id = SyncID(record.id) else { return }
        func link(_ kind: SyncRecord.Kind, _ had: SyncID?, _ lost: SyncID?, _ has: SyncID?) -> SyncID? {
            guard let had, lost == nil, has == nil, back.contains(SyncRecord(kind, had)) else { return has }
            return had
        }
        func link(_ entries: [Entry], _ had: [Entry], _ lost: [Entry]) -> [Entry] {
            entries.map { entry in
                guard let before = had.first(where: { $0.id == entry.id }), let after = lost.first(where: { $0.id == entry.id }) else { return entry }
                var entry = entry
                entry.machine = link(.machines, before.machine, after.machine, entry.machine)
                return entry
            }
        }
        switch record.kind {
        case .workouts:
            guard let had = before.workouts[id], let lost = after.workouts[id], var workout = workouts[id] else { return }
            workout.gym = link(.gyms, had.gym, lost.gym, workout.gym)
            workout.exercises = link(workout.exercises, had.exercises, lost.exercises)
            workouts[id] = workout
        case .templates:
            guard let had = before.templates[id], let lost = after.templates[id], var template = templates[id] else { return }
            template.gym = link(.gyms, had.gym, lost.gym, template.gym)
            template.exercises = link(template.exercises, had.exercises, lost.exercises)
            templates[id] = template
        case .gyms:
            guard let had = before.gyms[id], let lost = after.gyms[id], var gym = gyms[id] else { return }
            let again = had.machines.filter { back.contains(SyncRecord(.machines, $0)) && !lost.machines.contains($0) }
            gym.machines = Set(gym.machines + again).sorted()
            gyms[id] = gym
        case .exercises, .machines, .measurements, .catalogSettings, .templateOrder:
            return
        }
    }
}
