import Foundation

/// Where ids went, and the records that go the same way because two of them
/// have one name.
nonisolated extension DocumentMerge {
    // MARK: What all three know

    /// Every redirect any of them has. Where two say different things about
    /// one id, the one that sorts first stands — whichever side it came
    /// from, so both sides choose the same.
    static func union(_ tables: [SyncDocument.Redirects]) -> SyncDocument.Redirects {
        var all = SyncDocument.Redirects()
        for table in tables {
            for (id, target) in table.gyms {
                all.gyms[id] = min(all.gyms[id] ?? target, target)
            }
            for (id, target) in table.machines {
                all.machines[id] = min(all.machines[id] ?? target, target)
            }
            for (id, redirect) in table.exercises {
                if let known = all.exercises[id], text(known) <= text(redirect) { continue }
                all.exercises[id] = redirect
            }
        }
        return all
    }

    private static func text(_ redirect: SyncDocument.ExerciseRedirect) -> String {
        let target: String
        switch redirect.into {
        case .own(let id): target = "own/\(id)"
        case .catalog(let key): target = "catalog/\(key)"
        }
        return target + "|" + redirect.fields.map { "\($0.from)>\($0.to ?? "")" }.joined(separator: ",")
    }

    /// Every redirect led to its end: `A → B` and `B → C` are `A → C`.
    static func resolved(_ redirects: SyncDocument.Redirects) throws -> SyncDocument.Redirects {
        var ends = redirects
        ends.gyms = try followed(redirects.gyms, kind: "gyms")
        ends.machines = try followed(redirects.machines, kind: "machines")
        for id in redirects.exercises.keys.sorted() {
            guard var redirect = redirects.exercises[id] else { continue }
            var passed: Set<SyncID> = [id]
            while case .own(let target) = redirect.into, let next = redirects.exercises[target] {
                guard passed.insert(target).inserted else { throw Problem.redirectCycle("exercises/\(id)") }
                redirect = SyncDocument.ExerciseRedirect(into: next.into, fields: moves(redirect.fields, then: next.fields))
            }
            ends.exercises[id] = redirect
        }
        return ends
    }

    private static func followed(_ table: [SyncID: SyncID], kind: String) throws -> [SyncID: SyncID] {
        var ends = table
        for id in table.keys.sorted() {
            guard var target = table[id] else { continue }
            var passed: Set<SyncID> = [id]
            while let next = table[target] {
                guard passed.insert(target).inserted else { throw Problem.redirectCycle("\(kind)/\(id)") }
                target = next
            }
            ends[id] = target
        }
        return ends
    }

    /// Where the fields of the first exercise end up after two moves.
    private static func moves(_ first: [SyncDocument.FieldMove], then second: [SyncDocument.FieldMove]) -> [SyncDocument.FieldMove] {
        var onward: [String: String] = [:]
        for move in second {
            if let to = move.to, onward[move.from] == nil { onward[move.from] = to }
        }
        return first.map { move in
            let between = move.to ?? move.from
            let end = onward[between] ?? between
            return SyncDocument.FieldMove(from: move.from, to: end == move.from ? nil : end)
        }
    }

    // MARK: One name, one record

    /// Two machines of one name are one machine: the one with the greater id
    /// goes into the other, which takes its photo if it has none.
    static func fold(_ machines: inout Merged<SyncID, SyncDocument.Machine>, redirects: inout SyncDocument.Redirects, report: inout Report) {
        var byName: [String: SyncID] = [:]
        for id in machines.records.keys.sorted() {
            guard let machine = machines.records[id] else { continue }
            guard let keeper = byName[machine.name.exerciseKey] else {
                byName[machine.name.exerciseKey] = id
                continue
            }
            if machines.records[keeper]?.photo == nil {
                machines.records[keeper]?.photo = machine.photo
            }
            machines.records[id] = nil
            machines.stamps[id] = nil
            redirects.machines[id] = keeper
            report.folded.append(Report.Fold(record: "machines/\(id)", into: "\(keeper)"))
        }
    }

    /// The machines of every gym as they are now: those that went into
    /// another under that one, none that is gone, each once.
    static func stand(_ gyms: inout Merged<SyncID, SyncDocument.Gym>, in machines: [SyncID: SyncDocument.Machine], redirects: SyncDocument.Redirects) {
        for id in gyms.records.keys {
            guard let gym = gyms.records[id] else { continue }
            let standing = Set(gym.machines.map { redirects.machines[$0] ?? $0 }.filter { machines[$0] != nil }).sorted()
            if standing != gym.machines {
                gyms.records[id]?.machines = standing
            }
        }
    }

    /// Two gyms of one name are one gym, with the machines of both.
    static func fold(_ gyms: inout Merged<SyncID, SyncDocument.Gym>, redirects: inout SyncDocument.Redirects, report: inout Report) {
        var byName: [String: SyncID] = [:]
        for id in gyms.records.keys.sorted() {
            guard let gym = gyms.records[id] else { continue }
            guard let keeper = byName[gym.name.exerciseKey] else {
                byName[gym.name.exerciseKey] = id
                continue
            }
            let both = Set(gyms.records[keeper]?.machines ?? []).union(gym.machines).sorted()
            gyms.records[keeper]?.machines = both
            gyms.records[id] = nil
            gyms.stamps[id] = nil
            redirects.gyms[id] = keeper
            report.folded.append(Report.Fold(record: "gyms/\(id)", into: "\(keeper)"))
        }
    }

    /// Two own exercises of one name are one exercise if they log the same
    /// things: then what was logged with the one is the other's, field by
    /// field. If they do not, both stay, and the second one says so in its
    /// name — nobody can tell here which values would mean what.
    static func fold(_ exercises: inout Merged<SyncID, SyncDocument.Exercise>, redirects: inout SyncDocument.Redirects, report: inout Report) {
        var taken = Set(exercises.records.values.map(\.name.exerciseKey))
        var byName: [String: SyncID] = [:]
        for id in exercises.records.keys.sorted() {
            guard let exercise = exercises.records[id] else { continue }
            guard let keeper = byName[exercise.name.exerciseKey], let kept = exercises.records[keeper] else {
                byName[exercise.name.exerciseKey] = id
                continue
            }
            guard let moves = moves(from: exercise, into: kept) else {
                let plain = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
                var number = 2
                while taken.contains("\(plain) \(number)".exerciseKey) { number += 1 }
                let name = "\(plain) \(number)"
                taken.insert(name.exerciseKey)
                byName[name.exerciseKey] = id
                exercises.records[id]?.name = name
                report.renamed.append(Report.Rename(record: "exercises/\(id)", name: name))
                continue
            }
            if kept.photo == nil {
                exercises.records[keeper]?.photo = exercise.photo
            }
            exercises.records[id] = nil
            exercises.stamps[id] = nil
            redirects.exercises[id] = SyncDocument.ExerciseRedirect(into: .own(keeper), fields: moves)
            report.folded.append(Report.Fold(record: "exercises/\(id)", into: "\(keeper)"))
        }
    }

    /// Where each field of one exercise goes on another that logs the same:
    /// to the first field of its title and type that no other field went to,
    /// as `FieldMapping.suggested` pairs them. Nothing where the two differ —
    /// in whether they have sets, or in a field one has and the other lacks.
    private static func moves(from source: SyncDocument.Exercise, into target: SyncDocument.Exercise) -> [SyncDocument.FieldMove]? {
        guard source.tracksSets == target.tracksSets, source.fields.count == target.fields.count else { return nil }
        var used: Set<String> = []
        var moves: [SyncDocument.FieldMove] = []
        for field in source.fields {
            guard let match = target.fields.first(where: {
                !used.contains($0.key) && $0.label.exerciseKey == field.label.exerciseKey && $0.type == field.type
            }) else { return nil }
            used.insert(match.key)
            moves.append(SyncDocument.FieldMove(from: field.key, to: match.key))
        }
        return moves
    }
}
