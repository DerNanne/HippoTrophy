import Foundation

nonisolated extension FieldRecord {
    /// What the field is known by: its title and its kind. The key says
    /// nothing about it — two devices, or an own exercise and the catalog's,
    /// may have one key for two different fields.
    var shape: FieldShape { FieldShape(labelKey: label.exerciseKey, type: type) }
}

/// Where the fields of one exercise, or of what was logged with one, have
/// their place among the fields of another: each at most one, and none
/// shared. The one rule for that, which the import, the review of My
/// Exercises, merging, editing and `ExtraValues` all go by.
///
/// The same title and kind is the same field. Of the same kind alone it may
/// be, and only the user can say: 500 metres up would be 500 kilometres.
/// `export/field-fits.json` holds what comes out for the apps beside this one.
nonisolated struct FieldFit: Equatable {
    enum Place: Equatable {
        /// This field, by its key.
        case sure(String)
        /// One of these, by their keys: the same kind, another title.
        case maybe([String])
        /// None: nothing of its kind is left.
        case nowhere
    }

    /// One a field, in their order.
    let places: [Place]

    /// - Parameter isOneExercise: whether both are of one exercise of the
    ///   user's own. Then a key that was drawn says more than a title: another
    ///   device may have logged something before it heard of a new title.
    init(_ fields: [FieldRecord], into target: [FieldRecord], isOneExercise: Bool = false) {
        var places = [Place?](repeating: nil, count: fields.count)
        var free = target
        func pair(_ isSame: (FieldRecord, FieldRecord) -> Bool) {
            for (index, field) in fields.enumerated() where places[index] == nil {
                guard let match = free.firstIndex(where: { isSame(field, $0) }) else { continue }
                places[index] = .sure(free.remove(at: match).key)
            }
        }
        // Two fields of one title are told apart by their keys where those
        // are the same, and by their order where not.
        if isOneExercise { pair { $0.key == $1.key && $0.type == $1.type && FieldKey.isDrawn($0.key) } }
        pair { $0.key == $1.key && $0.shape == $1.shape }
        pair { $0.shape == $1.shape }

        var asked: [String: Int] = [:]
        for (index, field) in fields.enumerated() where places[index] == nil {
            let candidates = free.filter { $0.type == field.type }.map(\.key)
            asked[field.type, default: 0] += 1
            places[index] = asked[field.type]! <= candidates.count ? .maybe(candidates) : .nowhere
        }
        self.places = places.compactMap { $0 }
    }

    enum Verdict: String {
        /// Every field has its place.
        case fits
        /// Every field could have one, and the user has to say which.
        case maybe
        case doesNotFit
    }

    var verdict: Verdict {
        if places.contains(.nowhere) { return .doesNotFit }
        return places.contains { if case .maybe = $0 { true } else { false } } ? .maybe : .fits
    }
}

/// Why an exercise cannot go into another as it is.
nonisolated enum Misfit: Equatable {
    /// One has sets, and the other is logged once per workout.
    case sets
    /// One is bilateral, and the other unilateral.
    case sides
    /// These have no field to go to.
    case fields([String])
    /// Together they would have this many.
    case tooManyFields(Int)
}

/// What an entry has logged, as the fields it would take to log it: every
/// value that is filled, by key, title and kind, in the order they first
/// come. Help in place of a weight is the weight field's.
nonisolated struct LoggedFields {
    /// What a value says of the field it was logged under.
    struct ID: Hashable {
        let key: String
        let shape: FieldShape

        init(key: String, label: String, type: String) {
            self.key = key
            let isHelp = type == FieldType.assistance.rawValue
            shape = FieldRecord(
                key: key, label: isHelp ? FieldType.weight.displayName : label, type: isHelp ? FieldType.weight.rawValue : type
            ).shape
        }

        init(_ value: ValueRecord) { self.init(key: value.key, label: value.label, type: value.type) }
        init(_ field: FieldRecord) { self.init(key: field.key, label: field.label, type: field.type) }
    }

    let ids: [ID]
    /// With a key of its own each, also where one key was used for two.
    let fields: [FieldRecord]

    init(_ entry: EntryRecord) {
        var ids: [ID] = []
        var fields: [FieldRecord] = []
        let used = Set(entry.sets.flatMap(\.values).map(\.key))
        for value in entry.sets.flatMap(\.values) where !value.isEmpty {
            let id = ID(value)
            guard !ids.contains(id) else { continue }
            var key = value.key
            if fields.contains(where: { $0.key == key }) {
                key = FieldRecord.freeKey(from: fields.count + 1, taken: used.union(fields.map(\.key)))
            }
            let isHelp = value.type == FieldType.assistance.rawValue
            ids.append(id)
            fields.append(FieldRecord(key: key, label: isHelp ? FieldType.weight.displayName : value.label, type: id.shape.type))
        }
        self.ids = ids
        self.fields = fields
    }

    /// Where each value goes, given where each of `fields` does.
    func moves(_ keyRewrite: [String: String]) -> [ID: String] {
        Dictionary(zip(ids, fields).compactMap { id, field in keyRewrite[field.key].map { (id, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}

nonisolated extension ValueRecord {
    var isEmpty: Bool { FieldValue.isEmpty(textValue: text, numberValue: number) }
}

nonisolated extension FieldRecord {
    /// The first of `f1`, `f2`, … from `number` on that is not taken: the
    /// same on every device that does the same thing.
    static func freeKey(from number: Int, taken: Set<String>) -> String {
        var number = number
        while taken.contains("f\(number)") { number += 1 }
        return "f\(number)"
    }
}

nonisolated extension ExerciseRecord {
    /// The app never gives two fields of an exercise one key. A file that
    /// somebody wrote by hand may, and must not end the import.
    var withAKeyForEachField: ExerciseRecord {
        var record = self
        var taken = Set<String>()
        for index in record.fields.indices where !taken.insert(record.fields[index].key).inserted {
            let key = FieldRecord.freeKey(from: index + 1, taken: taken.union(fields.map(\.key)))
            taken.insert(key)
            record.fields[index].key = key
        }
        return record
    }
}

/// Where the values of an entry go in an exercise.
nonisolated struct EntryFit {
    let logged: LoggedFields
    /// One a field of `logged`.
    let places: [FieldFit.Place]
    /// What was logged under a field that goes, and goes with it: that field's
    /// key.
    let dropped: [LoggedFields.ID: String]

    /// - Parameters:
    ///   - source: the fields of the exercise the entry was logged with, as
    ///     they were, and
    ///   - keyRewrite: where each of them went. One that is not in it is gone.
    ///   - isOwn: whether that exercise is one of the user's own.
    ///   - target: the fields of the exercise the entry is one of now.
    init(
        _ entry: EntryRecord, from source: [FieldRecord] = [], keyRewrite: [String: String] = [:], isOwn: Bool = false, into target: [FieldRecord]
    ) {
        let logged = LoggedFields(entry)
        var places = [FieldFit.Place?](repeating: nil, count: logged.fields.count)
        var used = Set<String>()
        var dropped: [LoggedFields.ID: String] = [:]
        for (index, place) in FieldFit(logged.fields, into: source, isOneExercise: isOwn).places.enumerated() {
            guard case .sure(let key) = place else { continue }
            if let to = keyRewrite[key] {
                places[index] = .sure(to)
                used.insert(to)
            } else {
                places[index] = .nowhere
                dropped[logged.ids[index]] = key
            }
        }
        // The rest was logged under no field of its exercise.
        let rest = places.indices.filter { places[$0] == nil }
        let fit = FieldFit(rest.map { logged.fields[$0] }, into: target.filter { !used.contains($0.key) })
        for (index, place) in zip(rest, fit.places) { places[index] = place }
        self.logged = logged
        self.places = places.compactMap { $0 }
        self.dropped = dropped
    }

    /// Where the values go that have their place for sure.
    var sureMoves: [LoggedFields.ID: String] {
        var moves: [LoggedFields.ID: String] = [:]
        for (id, place) in zip(logged.ids, places) {
            if case .sure(let key) = place { moves[id] = key }
        }
        return moves
    }

    /// The same where that is all of them.
    var moves: [LoggedFields.ID: String]? {
        let moves = sureMoves
        return moves.count == logged.ids.count ? moves : nil
    }
}
