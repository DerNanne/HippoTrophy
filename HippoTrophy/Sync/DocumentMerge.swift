import Foundation

/// Brings two versions of a document together, knowing the one both began
/// with: what this device holds, what the server holds, and the document the
/// server last gave this device.
///
/// A record is the unit. A workout with all its sets wins or loses as a
/// whole, and so does a template, an exercise, a gym, a machine, a catalog
/// setting, a workout's measurements, and the order of the shelf. Which one
/// wins is said once, in `table`.
///
/// Pure: no store, no clock, no network. The web app computes the same
/// (`web/client/src/lib/merge.ts`); the cases in `export/merge-cases.json`
/// hold the two together.
nonisolated enum DocumentMerge {
    enum Problem: Error, Equatable {
        /// A redirect that leads back to where it began, named by the record
        /// it begins at: no document is written with one.
        case redirectCycle(String)
        /// An entry that says no name, of an exercise nobody knows a name for.
        case unnamedEntry(SyncID)
    }

    enum Side: String, Codable {
        case own, server
    }

    /// What the merge did that somebody may want to be told. Records are
    /// named `<kind>/<id>`, the order of the shelf `templateOrder`.
    struct Report: Codable, Equatable {
        struct Conflict: Codable, Equatable {
            var record: String
            var winner: Side
        }

        struct Kept: Codable, Equatable {
            var record: String
            var deletedBy: Side
        }

        struct Fold: Codable, Equatable {
            var record: String
            /// The id it went into.
            var into: String
        }

        struct Rename: Codable, Equatable {
            var record: String
            var name: String
        }

        /// What only the server had done since the base, taken as it is.
        var serverCreated: [String] = []
        var serverChanged: [String] = []
        var serverDeleted: [String] = []
        /// Records both sides changed, or both made, each its own way.
        var conflicts: [Conflict] = []
        /// Records one side deleted and the other changed: they stay.
        var kept: [Kept] = []
        /// Two records under one name, made one.
        var folded: [Fold] = []
        /// Two exercises under one name that log different things: the
        /// second one goes by another name.
        var renamed: [Rename] = []
    }

    struct Outcome: Equatable {
        var result: SyncDocument
        var report: Report
    }

    static func merge(base: SyncDocument, own: SyncDocument, server: SyncDocument) throws -> Outcome {
        var report = Report()
        var result = SyncDocument()

        // 1. Where ids went, as all three know it.
        var redirects = try resolved(union([base.redirects, own.redirects, server.redirects]))

        // 2. Master data, each record by the table.
        var machines = table(
            "machines", base: base.machines, own: own.machines, server: server.machines,
            ownStamps: own.stamps.machines, serverStamps: server.stamps.machines,
            wentElsewhere: { redirects.machines[$0] != nil }, report: &report
        )
        // A gym lists machines: one that went into another earlier is that
        // other one in all three, before anybody compares.
        let known = redirects.machines
        var gyms = table(
            "gyms", base: listing(base.gyms, by: known), own: listing(own.gyms, by: known), server: listing(server.gyms, by: known),
            ownStamps: own.stamps.gyms, serverStamps: server.stamps.gyms,
            wentElsewhere: { redirects.gyms[$0] != nil }, report: &report
        )
        var exercises = table(
            "exercises", base: base.exercises, own: own.exercises, server: server.exercises,
            ownStamps: own.stamps.exercises, serverStamps: server.stamps.exercises,
            wentElsewhere: { redirects.exercises[$0] != nil }, report: &report
        )
        let settings = table(
            "catalogSettings", base: base.catalogSettings, own: own.catalogSettings, server: server.catalogSettings,
            ownStamps: own.stamps.catalogSettings, serverStamps: server.stamps.catalogSettings,
            wentElsewhere: { _ in false }, report: &report
        )
        // The catalog is no record: the newest app's stands.
        result.catalog = own.catalog.writtenByBuild > server.catalog.writtenByBuild ? own.catalog : server.catalog
        // Nor is who wrote: what got to the server, the server knows.
        result.writes = server.writes

        // 3. One name, one record.
        fold(&machines, redirects: &redirects, report: &report)
        redirects = try resolved(redirects)
        stand(&gyms, in: machines.records, redirects: redirects)
        fold(&gyms, redirects: &redirects, report: &report)
        fold(&exercises, redirects: &redirects, report: &report)
        redirects = try resolved(redirects)

        result.machines = machines.records
        result.gyms = gyms.records
        result.exercises = exercises.records
        result.catalogSettings = settings.records
        result.redirects = redirects

        // 4. The three say the same thing the same way: references follow
        // the redirects, names follow the exercises and the catalog there are
        // now. What that changes in a record is no change of anybody's.
        let normalizer = Normalizer(result: result, base: base, own: own, server: server)
        let (b, e, s) = (try normalizer.sessions(of: base), try normalizer.sessions(of: own), try normalizer.sessions(of: server))

        // 5. Templates, workouts, what was measured, the shelf.
        let templates = table(
            "templates", base: b.templates, own: e.templates, server: s.templates,
            ownStamps: own.stamps.templates, serverStamps: server.stamps.templates,
            wentElsewhere: { _ in false }, report: &report
        )
        let workouts = table(
            "workouts", base: b.workouts, own: e.workouts, server: s.workouts,
            ownStamps: own.stamps.workouts, serverStamps: server.stamps.workouts,
            wentElsewhere: { _ in false }, report: &report
        )
        let measurements = table(
            "measurements", base: base.measurements, own: own.measurements, server: server.measurements,
            ownStamps: own.stamps.measurements, serverStamps: server.stamps.measurements,
            wentElsewhere: { _ in false }, report: &report
        )
        let order = value(
            "templateOrder", base: base.templateOrder, own: own.templateOrder, server: server.templateOrder,
            ownStamp: own.stamps.templateOrder, serverStamp: server.stamps.templateOrder, report: &report
        )
        result.templates = templates.records
        result.workouts = workouts.records
        result.measurements = measurements.records
        result.templateOrder = order.value
        result.stamps = SyncDocument.Stamps(
            exercises: exercises.stamps, machines: machines.stamps, gyms: gyms.stamps,
            templates: templates.stamps, workouts: workouts.stamps, measurements: measurements.stamps,
            catalogSettings: settings.stamps, templateOrder: order.stamp
        )

        // 6. What has to hold of any document.
        settle(&result, report: &report)
        return Outcome(result: result, report: report)
    }

    /// The gyms with their machines under the ids they have now.
    private static func listing(_ gyms: [SyncID: SyncDocument.Gym], by redirects: [SyncID: SyncID]) -> [SyncID: SyncDocument.Gym] {
        guard !redirects.isEmpty else { return gyms }
        return gyms.mapValues { gym in
            var gym = gym
            gym.machines = Set(gym.machines.map { redirects[$0] ?? $0 }).sorted()
            return gym
        }
    }

    // MARK: The table

    /// The records of one kind, with their stamps.
    struct Merged<Key: Hashable, Value> {
        var records: [Key: Value] = [:]
        var stamps: [Key: Date] = [:]
    }

    /// Which version of every record stands:
    ///
    /// - both sides have the same: that one;
    /// - only the server did something to it (made, changed, deleted): the
    ///   server's;
    /// - only this device did: this device's;
    /// - both changed it, or both made it, each its own way: the one stamped
    ///   later, the server's when the stamps are the same;
    /// - one deleted it and the other changed it: the changed one stays —
    ///   unless it went into another record, then it is gone.
    static func table<Key: Hashable & Comparable, Value: Equatable>(
        _ kind: String,
        base: [Key: Value], own: [Key: Value], server: [Key: Value],
        ownStamps: [Key: Date], serverStamps: [Key: Date],
        wentElsewhere: (Key) -> Bool,
        report: inout Report
    ) -> Merged<Key, Value> {
        var merged = Merged<Key, Value>()
        for id in Set(base.keys).union(own.keys).union(server.keys).sorted() {
            let (b, e, s) = (base[id], own[id], server[id])
            let record = "\(kind)/\(id)"
            let winner: Side
            if e == s {
                winner = .server
            } else if e == b {
                winner = .server
                if b == nil {
                    report.serverCreated.append(record)
                } else if s == nil {
                    report.serverDeleted.append(record)
                } else {
                    report.serverChanged.append(record)
                }
            } else if s == b {
                winner = .own
            } else if e != nil, s != nil {
                winner = isLater(ownStamps[id], than: serverStamps[id]) ? .own : .server
                report.conflicts.append(Report.Conflict(record: record, winner: winner))
            } else if wentElsewhere(id) {
                continue
            } else {
                winner = e == nil ? .server : .own
                report.kept.append(Report.Kept(record: record, deletedBy: e == nil ? .own : .server))
            }
            switch winner {
            case .own:
                merged.records[id] = e
                merged.stamps[id] = e == nil ? nil : ownStamps[id]
            case .server:
                merged.records[id] = s
                // The server's stamp where both have the same: a document
                // that says nothing new is not written again.
                merged.stamps[id] = s == nil ? nil : serverStamps[id] ?? (e == s ? ownStamps[id] : nil)
            }
        }
        return merged
    }

    /// The same table for the one value that is no record: the order of the
    /// shelf. It is always there, so nobody deletes it.
    static func value<Value: Equatable>(
        _ name: String, base: Value, own: Value, server: Value, ownStamp: Date?, serverStamp: Date?, report: inout Report
    ) -> (value: Value, stamp: Date?) {
        if own == server {
            return (server, serverStamp ?? ownStamp)
        }
        if own == base {
            report.serverChanged.append(name)
            return (server, serverStamp)
        }
        if server == base {
            return (own, ownStamp)
        }
        let winner: Side = isLater(ownStamp, than: serverStamp) ? .own : .server
        report.conflicts.append(Report.Conflict(record: name, winner: winner))
        return winner == .own ? (own, ownStamp) : (server, serverStamp)
    }

    /// A record without a stamp is older than any with one.
    static func isLater(_ stamp: Date?, than other: Date?) -> Bool {
        guard let stamp else { return false }
        guard let other else { return true }
        return stamp > other
    }

    // MARK: What has to hold

    /// A gym, a machine or a workout that is gone takes nothing with it but
    /// what pointed at it; the shelf lists every template on it once.
    static func settle(_ result: inout SyncDocument, report: inout Report) {
        for id in result.templates.keys {
            result.templates[id]?.forget(gymsBut: result.gyms, machinesBut: result.machines)
        }
        for id in result.workouts.keys {
            result.workouts[id]?.forget(gymsBut: result.gyms, machinesBut: result.machines)
        }

        // Listed once, in the order given; one the list does not know stands
        // first, as a new or restored template does: the one changed last
        // before the others.
        var listed: Set<SyncID> = []
        let onShelf = result.templates.filter { $0.value.deletedAt == nil }
        let order = result.templateOrder.filter { onShelf[$0] != nil && listed.insert($0).inserted }
        let stamps = result.stamps.templates
        let unlisted = onShelf.keys.filter { !listed.contains($0) }.sorted { first, second in
            stamps[first] == stamps[second] ? first < second : isLater(stamps[first], than: stamps[second])
        }
        result.templateOrder = unlisted + order

        // What was measured goes with its workout, whatever the table said
        // of it alone — and the report says nothing of what is not there.
        let orphaned = Set(result.measurements.keys.filter { result.workouts[$0] == nil }.map { "measurements/\($0)" })
        if !orphaned.isEmpty {
            result.measurements = result.measurements.filter { result.workouts[$0.key] != nil }
            report.serverCreated.removeAll { orphaned.contains($0) }
            report.serverChanged.removeAll { orphaned.contains($0) }
            report.conflicts.removeAll { orphaned.contains($0.record) }
            report.kept.removeAll { orphaned.contains($0.record) }
        }
        result.stamps.exercises = result.stamps.exercises.filter { result.exercises[$0.key] != nil }
        result.stamps.machines = result.stamps.machines.filter { result.machines[$0.key] != nil }
        result.stamps.gyms = result.stamps.gyms.filter { result.gyms[$0.key] != nil }
        result.stamps.templates = result.stamps.templates.filter { result.templates[$0.key] != nil }
        result.stamps.workouts = result.stamps.workouts.filter { result.workouts[$0.key] != nil }
        result.stamps.measurements = result.stamps.measurements.filter { result.measurements[$0.key] != nil }
        result.stamps.catalogSettings = result.stamps.catalogSettings.filter { result.catalogSettings[$0.key] != nil }
    }
}

nonisolated private extension SyncDocument.Template {
    mutating func forget(gymsBut gyms: [SyncID: SyncDocument.Gym], machinesBut machines: [SyncID: SyncDocument.Machine]) {
        if let gym, gyms[gym] == nil { self.gym = nil }
        for index in exercises.indices {
            if let machine = exercises[index].machine, machines[machine] == nil { exercises[index].machine = nil }
        }
    }
}

nonisolated private extension SyncDocument.Workout {
    mutating func forget(gymsBut gyms: [SyncID: SyncDocument.Gym], machinesBut machines: [SyncID: SyncDocument.Machine]) {
        if let gym, gyms[gym] == nil { self.gym = nil }
        for index in exercises.indices {
            if let machine = exercises[index].machine, machines[machine] == nil { exercises[index].machine = nil }
        }
    }
}
