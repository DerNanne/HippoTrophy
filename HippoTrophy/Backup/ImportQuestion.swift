import Foundation

/// What only the user can say of an exercise in the file: it has values of a
/// kind the catalog's exercise of its name logs too, under a title that one
/// does not have. They are the same thing, or they are not; until that is
/// said, nothing is imported.
struct ImportQuestion: Identifiable, Equatable {
    /// One question an exercise, about how the file describes it or about
    /// what the file logged under the catalog's.
    enum ID: Hashable {
        case exercise(ExerciseIdentity)
        /// By catalog key.
        case logged(String)
    }

    /// Which of the fields asked about: by title and kind, and where an
    /// exercise has several of one, by their order.
    struct FieldID: Hashable {
        let shape: FieldShape
        let number: Int
    }

    struct Field: Identifiable, Equatable {
        let id: FieldID
        let label: String
        /// The first value the file has for it, as the app shows it.
        let example: String?
        /// The fields of the catalog's exercise it may be.
        let candidates: [FieldRecord]
    }

    let id: ID
    /// What the catalog calls the exercise.
    let name: String
    let fields: [Field]
    /// The fields logged together, which cannot go to one.
    let together: [Set<FieldID>]

    enum Answer: Equatable {
        /// It stays the user's own.
        case own
        /// It is the catalog's: the key of the field each of them is there.
        /// Not answered while one is missing.
        case catalog([FieldID: String])
    }

    /// The answer "the catalog's", as far as there is nothing to choose.
    var catalogsAnswer: Answer {
        var picked: [FieldID: String] = [:]
        while let (field, key) = fields.lazy.compactMap({ field -> (FieldID, String)? in
            guard picked[field.id] == nil else { return nil }
            let left = candidates(for: field, given: picked)
            return left.count == 1 ? (field.id, left[0].key) : nil
        }).first {
            picked[field] = key
        }
        return .catalog(picked)
    }

    /// What a field may still be, with the others picked as they are.
    func candidates(for field: Field, given picked: [FieldID: String]) -> [FieldRecord] {
        let taken = Set(together.filter { $0.contains(field.id) }.joined().filter { $0 != field.id }.compactMap { picked[$0] })
        return field.candidates.filter { !taken.contains($0.key) }
    }

    func isSettled(by answer: Answer?) -> Bool {
        switch answer {
        case nil: false
        case .own: true
        case .catalog(let picked):
            fields.allSatisfy { field in
                picked[field.id].map { key in candidates(for: field, given: picked).contains { $0.key == key } } ?? false
            }
        }
    }
}

extension ImportQuestion {
    /// The fields of `fit` that may be one of the catalog's, each called so
    /// that it is found again.
    static func open(_ fields: [FieldRecord], _ places: [FieldFit.Place]) -> [(id: FieldID, field: FieldRecord, candidates: [String])] {
        var counted: [FieldShape: Int] = [:]
        return zip(fields, places).compactMap { field, place in
            guard case .maybe(let candidates) = place else { return nil }
            counted[field.shape, default: 0] += 1
            return (FieldID(shape: field.shape, number: counted[field.shape]!), field, candidates)
        }
    }

    /// Of an exercise the file describes.
    init(of record: ExerciseRecord, _ fit: FieldFit, catalog: ExerciseRecord, loggedIn entries: [EntryRecord]) {
        let open = Self.open(record.fields, fit.places)
        id = .exercise(record.identity)
        name = catalog.name
        fields = open.map { id, field, candidates in
            Field(id: id, label: field.label, example: Self.example(of: field, in: entries), candidates: catalog.fields.filter { candidates.contains($0.key) })
        }
        together = [Set(open.map(\.id))]
    }

    /// Of what the file logged under a catalog exercise, one question for
    /// all of it. A field is asked about with what it may be in every entry
    /// that has it. An entry that this leaves without an answer is not in it:
    /// it becomes the user's own.
    init?(loggedUnder key: String, catalog: ExerciseRecord, _ entries: [(entry: EntryRecord, fit: EntryFit)]) {
        var found: [Field] = []
        var together: [Set<FieldID>] = []
        for (entry, fit) in entries {
            let open = Self.open(fit.logged.fields, fit.places)
            var next = found
            for (id, field, candidates) in open {
                let known = next.firstIndex { $0.id == id }
                let left = (known.map { next[$0].candidates } ?? catalog.fields).filter { candidates.contains($0.key) }
                let asked = Field(
                    id: id, label: known.map { next[$0].label } ?? field.label,
                    example: known.flatMap { next[$0].example } ?? Self.example(of: field, in: [entry]), candidates: left
                )
                if let known { next[known] = asked } else { next.append(asked) }
            }
            let groups = together + [Set(open.map(\.id))]
            guard groups.allSatisfy({ group in Self.canAll(next.filter { group.contains($0.id) }) }) else { continue }
            (found, together) = (next, groups)
        }
        guard !found.isEmpty else { return nil }
        id = .logged(key)
        name = catalog.name
        fields = found
        self.together = together
    }

    /// Whether each can have one of its candidates for itself.
    private static func canAll(_ fields: [Field], but taken: Set<String> = []) -> Bool {
        guard let first = fields.first else { return true }
        return first.candidates.contains { !taken.contains($0.key) && canAll(Array(fields.dropFirst()), but: taken.union([$0.key])) }
    }

    /// Where the values of an entry go by an answer that is one: nil for an
    /// entry the question was not about.
    func moves(for fit: EntryFit, answer: Answer?) -> [LoggedFields.ID: String]? {
        guard isSettled(by: answer), case .catalog(let picked) = answer else { return nil }
        let open = Self.open(fit.logged.fields, fit.places)
        guard fit.sureMoves.count + open.count == fit.logged.ids.count else { return nil }
        var rewrite: [String: String] = [:]
        for (field, place) in zip(fit.logged.fields, fit.places) {
            if case .sure(let key) = place { rewrite[field.key] = key }
        }
        for (id, field, candidates) in open {
            guard let key = picked[id], candidates.contains(key), !rewrite.values.contains(key) else { return nil }
            rewrite[field.key] = key
        }
        return fit.logged.moves(rewrite)
    }

    /// Where the fields of the exercise go by an answer that is one.
    func keyRewrite(of record: ExerciseRecord, _ fit: FieldFit, answer: Answer?) -> [String: String]? {
        guard isSettled(by: answer), case .catalog(let picked) = answer else { return nil }
        var rewrite = FieldMapping(record.fields, fit).keyRewrite
        for (id, field, _) in Self.open(record.fields, fit.places) { rewrite[field.key] = picked[id] }
        return rewrite
    }

    private static func example(of field: FieldRecord, in entries: [EntryRecord]) -> String? {
        let filled = entries.lazy.flatMap(\.sets).flatMap(\.values).filter { !$0.isEmpty }
        guard let value = filled.first(where: { LoggedFields.ID($0) == LoggedFields.ID(field) }) ?? filled.first(where: { LoggedFields.ID($0).shape == field.shape })
        else { return nil }
        return FieldValue(
            fieldKey: value.key, label: value.label, typeRawValue: value.type, orderIndex: 0, textValue: value.text, numberValue: value.number
        ).displayText(unit: .current)
    }
}

// MARK: - In words

extension ImportQuestion {
    /// "Running has Avg. Pulse (e.g. 151). The catalog's Running has no
    /// field of that name."
    var text: String {
        let named = fields.map { field in field.example.map { "\(field.label) (e.g. \($0))" } ?? field.label }
        return "\(name) has \(ListFormat.text(named)). The catalog's \(name) has no \(fields.count == 1 ? "field of that name" : "fields of those names")."
    }

    /// "Avg. Pulse becomes Heart Rate", as far as there is one answer.
    var catalogText: String {
        guard case .catalog(let picked) = catalogsAnswer else { return "" }
        let sure = fields.compactMap { field in
            picked[field.id].flatMap { key in field.candidates.first { $0.key == key } }.map { "\(field.label) becomes \($0.label)" }
        }
        let open = fields.filter { picked[$0.id] == nil }.map(\.label)
        return ListFormat.text(sure + (open.isEmpty ? [] : ["\(sure.isEmpty ? "You" : "you") pick the \(open.count == 1 ? "field" : "fields") for \(ListFormat.text(open))"]))
    }

    /// "Avg. Pulse stays as it is"
    var ownText: String {
        "\(ListFormat.text(fields.map(\.label))) \(fields.count == 1 ? "stays as it is" : "stay as they are")"
    }
}

extension Misfit {
    /// Why the file's exercise does not go into the one here.
    func text(name: String, isCatalogs: Bool) -> String {
        let here = isCatalogs ? "the catalog's \(name)" : "your \(name)"
        switch self {
        case .sets: return "One of the two has sets and the other has none, so it cannot be \(here)."
        case .sides: return "One of the two is bilateral and the other unilateral, so it cannot be \(here)."
        case .fields(let labels): return "\(ListFormat.text(labels)) \(labels.count == 1 ? "has" : "have") no field in \(here)."
        case .tooManyFields(let count): return "Together with \(here) it would have \(count) fields, and \(ExerciseDefinition.maxFields) is the most an exercise can hold."
        }
    }
}
