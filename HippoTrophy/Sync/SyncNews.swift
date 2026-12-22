import Foundation

/// What one run did here, for the user: kept in a file until it was told, or
/// the end of the app would keep it from them.
nonisolated struct SyncNews: Codable, Equatable {
    /// What there is to say of a record beside what became of it.
    enum Remark: Codable, Equatable {
        /// Both sides changed it, each its own way. One version stands, the
        /// other is in `other`.
        case clashed(stands: DocumentMerge.Side)
        /// One side deleted it and the other changed it: it is there.
        case kept(deletedBy: DocumentMerge.Side)
        /// It went into another record, for good.
        case merged(name: String, into: String)
        /// Another record went into it.
        case tookIn
        /// It goes by another name now: one of its name logs other things.
        case renamed
        /// It only follows another record: a workout whose gym is gone.
        case follows

        var isClash: Bool {
            if case .clashed = self { return true }
            return false
        }

        /// Whether this device and another one did something to it.
        var isOfBothSides: Bool {
            if case .kept = self { return true }
            return isClash
        }
    }

    var version = SyncAnchor.currentVersion
    /// The anchor's `turn` once the run is done.
    var turn: SyncID
    var report: DocumentMerge.Report
    /// The records the run changed here, as they are since, and those on
    /// which this device's version stood against another.
    var stands = SyncAnchor.Versions()
    /// The same records in the version that does not stand: what was here
    /// before, or what the other device had.
    var other = SyncAnchor.Versions()
    var remarks: [SyncRecord: Remark] = [:]
    var labels: [SyncRecord: SyncLabel] = [:]
    /// What the own exercises in `other` were called: an entry leaves its
    /// name to the exercise, which may be gone when it is taken back.
    var exerciseNames: [SyncID: String] = [:]

    /// With nothing but the report: where this device was given everything
    /// there is, nobody wants to read all of it, let alone take it back.
    init(turn: SyncID, report: DocumentMerge.Report) {
        self.turn = turn
        self.report = report
    }

    /// - Parameters:
    ///   - changed: the records the run writes into the store.
    ///   - before: how the store read.
    ///   - after: how it reads since.
    ///   - merged: what both sides came to, with where ids went.
    ///   - server: the document there.
    ///   - unseen: what was measured here over workouts that go, where the
    ///     sync may not look at it. It goes with them.
    init(
        turn: SyncID, report: DocumentMerge.Report, changed: Set<SyncRecord>,
        before: SyncDocument, after: SyncDocument, merged: SyncDocument, server: SyncDocument, unseen: SyncAnchor.Versions
    ) {
        self.init(turn: turn, report: report)
        let named = Self.named(in: report)
        for record in changed where !Self.isOldTrash(record, before: before, after: after) {
            stands.note(record, from: after)
            other.note(record, from: before)
            if !named.contains(record) || Self.onlyFollows(record, before: before, after: after) { remarks[record] = .follows }
        }
        for record in unseen.records {
            stands.note(record, from: after)
            other.note(record, from: unseen.document)
            remarks[record] = nil
        }
        for conflict in report.conflicts {
            guard let record = SyncRecord(conflict.record) else { continue }
            if conflict.winner == .own, before.holds(record), record.kind != .templateOrder {
                stands.note(record, from: after)
                other.note(record, from: server)
            }
            if stands.records.contains(record), record.kind != .templateOrder { remarks[record] = .clashed(stands: conflict.winner) }
        }
        for kept in report.kept {
            guard let record = SyncRecord(kept.record), after.holds(record) else { continue }
            remarks[record] = .kept(deletedBy: kept.deletedBy)
        }
        note(merged.redirects, folded: report.folded, before: before, after: after, server: server)
        for renamed in report.renamed {
            guard let record = SyncRecord(renamed.record), after.holds(record) else { continue }
            remarks[record] = .renamed
        }
        for record in stands.records.union(remarks.keys) {
            labels[record] = after.label(of: record) ?? before.label(of: record) ?? server.label(of: record)
        }
        for document in [server, before] {
            for (id, exercise) in document.exercises { exerciseNames[id] = exercise.name }
        }
        let used = other.document.ownExercises
        exerciseNames = exerciseNames.filter { used.contains($0.key) }
    }

    /// Records that went into others: those folded just now, and those that
    /// are gone here because another device merged them.
    private mutating func note(
        _ redirects: SyncDocument.Redirects, folded: [DocumentMerge.Report.Fold], before: SyncDocument, after: SyncDocument, server: SyncDocument
    ) {
        let folded = Set(folded.compactMap { SyncRecord($0.record) })
        for (record, target) in redirects.records where folded.contains(record) || (before.holds(record) && !after.holds(record)) {
            guard let name = (before.label(of: record) ?? server.label(of: record))?.name else { continue }
            let goal: String? = if let target {
                (after.label(of: target) ?? server.label(of: target))?.name
            } else {
                SyncID(record.id).flatMap { redirects.exercises[$0] }.flatMap { after.name(of: $0.into) }
            }
            remarks[record] = .merged(name: name, into: goal ?? name)
            if let target, folded.contains(record), stands.records.contains(target) { remarks[target] = .tookIn }
        }
    }

    private static func named(in report: DocumentMerge.Report) -> Set<SyncRecord> {
        Set((report.serverCreated + report.serverChanged + report.serverDeleted + report.conflicts.map(\.record) + report.kept.map(\.record))
            .compactMap { SyncRecord($0) })
    }

    /// Gone from Recently Deleted: it was thrown away long before.
    private static func isOldTrash(_ record: SyncRecord, before: SyncDocument, after: SyncDocument) -> Bool {
        guard record.kind == .templates, let id = SyncID(record.id) else { return false }
        return before.templates[id]?.deletedAt != nil && after.templates[id] == nil
    }

    /// Whether the two versions of a record differ only in what another one
    /// brought with it: a gym or a machine that is gone, a field that has
    /// another title.
    private static func onlyFollows(_ record: SyncRecord, before: SyncDocument, after: SyncDocument) -> Bool {
        let id = SyncID(record.id)
        switch record.kind {
        case .workouts:
            guard let id, let one = before.workouts[id], let other = after.workouts[id] else { return false }
            return one.plain(in: after) == other.plain(in: after)
        case .templates:
            guard let id, let one = before.templates[id], let other = after.templates[id] else { return false }
            return one.plain(in: after) == other.plain(in: after)
        case .templateOrder:
            let (one, other) = (before.templateOrder, after.templateOrder)
            return one.filter(Set(other).contains) == other.filter(Set(one).contains)
        case .gyms:
            guard let id, let one = before.gyms[id], let other = after.gyms[id] else { return false }
            return one.plain(in: after) == other.plain(in: after)
        case .exercises, .machines, .measurements, .catalogSettings:
            return false
        }
    }
}

// MARK: - What belongs to other records

nonisolated private extension SyncDocument.Workout {
    func plain(in document: SyncDocument) -> Self {
        var plain = self
        if let gym, document.gyms[gym] == nil { plain.gym = nil }
        plain.exercises = exercises.map { $0.plain(in: document) }
        return plain
    }
}

nonisolated private extension SyncDocument.Template {
    func plain(in document: SyncDocument) -> Self {
        var plain = self
        if let gym, document.gyms[gym] == nil { plain.gym = nil }
        plain.exercises = exercises.map { $0.plain(in: document) }
        return plain
    }
}

nonisolated private extension SyncDocument.Gym {
    func plain(in document: SyncDocument) -> Self {
        var plain = self
        plain.machines = machines.filter { document.machines[$0] != nil }
        return plain
    }
}

nonisolated private extension SyncDocument.Entry {
    /// Without its name, which is its exercise's, and without the titles of
    /// the fields and those with nothing in them, which are, too.
    func plain(in document: SyncDocument) -> Self {
        var plain = self
        plain.name = nil
        if let machine, document.machines[machine] == nil { plain.machine = nil }
        for index in plain.sets.indices {
            plain.sets[index].values = plain.sets[index].values
                .filter { $0.text != nil || $0.number != nil }
                .map { SyncDocument.Value(key: $0.key, label: "", type: "", text: $0.text, number: $0.number) }
                .sorted { $0.key < $1.key }
        }
        return plain
    }
}

nonisolated extension SyncDocument {
    func name(of exercise: ExerciseRef) -> String? {
        switch exercise {
        case .own(let id): exercises[id]?.name
        case .catalog(let key): catalog.exercises[key]?.name
        }
    }

    /// The records a workout, a template or a gym points at.
    func references(of record: SyncRecord) -> Set<SyncRecord> {
        guard let id = SyncID(record.id) else { return [] }
        let (gym, entries): (SyncID?, [Entry])
        switch record.kind {
        case .workouts: (gym, entries) = (workouts[id]?.gym, workouts[id]?.exercises ?? [])
        case .templates: (gym, entries) = (templates[id]?.gym, templates[id]?.exercises ?? [])
        case .gyms: return Set((gyms[id]?.machines ?? []).map { SyncRecord(.machines, $0) })
        case .exercises, .machines, .measurements, .catalogSettings, .templateOrder: return []
        }
        var references = Set(entries.compactMap { $0.machine.map { SyncRecord(.machines, $0) } })
        if let gym { references.insert(SyncRecord(.gyms, gym)) }
        for entry in entries {
            if case .own(let id) = entry.exercise { references.insert(SyncRecord(.exercises, id)) }
        }
        return references
    }

    /// The own exercises its workouts and templates are done with.
    var ownExercises: Set<SyncID> {
        Set((workouts.values.flatMap(\.exercises) + templates.values.flatMap(\.exercises)).compactMap { entry in
            guard case .own(let id) = entry.exercise else { return nil }
            return id
        })
    }
}
