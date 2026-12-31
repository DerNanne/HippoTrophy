import Foundation

/// A field being configured in the exercise editor. It only reaches a
/// `FieldDefinition` on Save.
struct FieldDraft: Identifiable {
    let id = UUID()
    var key: String
    var label: String = ""
    var type: FieldType = .number
    /// The stored field this came from; `nil` for a field added in this editor.
    var storedID: UUID?
    /// The type this field had when the editor opened — what a logged value would
    /// be converted from.
    var originalType: FieldType?
    /// Marked for deletion, and still on screen until Save.
    var isRemoved = false

    // Built while a `View.init` runs, which is not on the main actor.
    nonisolated init(key: String) {
        self.key = key
    }

    /// A standard field: title and kind are fixed, only its presence is chosen.
    nonisolated init(standard type: FieldType) {
        self.key = type.standardKey ?? type.rawValue
        self.label = type.displayName
        self.type = type
    }

    nonisolated init(stored: FieldDefinition) {
        self.key = stored.key
        self.label = stored.label
        self.type = stored.type
        self.storedID = stored.id
        self.originalType = stored.type
    }

    /// A field as it was stored, without a store — what the tests build.
    init(key: String, label: String, type: FieldType, storedID: UUID?, originalType: FieldType?, isRemoved: Bool = false) {
        self.key = key
        self.label = label
        self.type = type
        self.storedID = storedID
        self.originalType = originalType
        self.isRemoved = isRemoved
    }

    /// The field as Save writes it.
    var record: FieldRecord {
        FieldRecord(key: key, label: label.trimmingCharacters(in: .whitespacesAndNewlines), type: type.rawValue)
    }
}

/// What saving an edited exercise does to what is already logged from it.
///
/// Decided here, applied by `ExerciseMerging`, and both by the same
/// `FieldEdit`. The editor shows the lines this returns — under each field,
/// and together in the confirmation before Save. A retitled or reordered field
/// costs nothing and gets no line.
///
/// The Android app says the same in the same words: `FieldChangeImpact.kt`.
struct FieldChangeImpact {
    struct Line: Equatable {
        /// The draft the line belongs to; `nil` for a line about no field on
        /// screen — the split.
        var fieldID: UUID?
        var label: String
        var text: String
        /// How many logged values are gone afterwards.
        var lost = 0

        var isDestructive: Bool { lost > 0 }
    }

    let lines: [Line]

    /// Nothing is logged with an exercise that is only being made.
    static let none = FieldChangeImpact(lines: [])

    private init(lines: [Line]) {
        self.lines = lines
    }

    /// - Parameters:
    ///   - before: the exercise as it is stored.
    ///   - drafts: its fields as they would be saved.
    ///   - tracksSets: whether it would track sets.
    ///   - logged: every entry logged from it, templates' included.
    init(before: ExerciseRecord, drafts: ExerciseFieldDrafts, tracksSets: Bool, logged: [LoggedEntry]) {
        let hits = Hits(FieldEdit(before: before.fields, after: drafts.activeInSetOrder.map(\.record), isOwn: before.catalogKey == nil), logged)
        let trained = Set(logged.filter { !$0.isInTemplate }.map(\.workoutID))
        lines = drafts.allInSetOrder.compactMap { field in
            Self.impact(of: field, hits: hits, trained: trained).map { text, lost in
                Line(fieldID: field.id, label: Self.title(field.label), text: text, lost: lost)
            }
        } + [before.tracksSets && !tracksSets ? Self.split(logged) : nil].compactMap(\.self)
    }

    var isEmpty: Bool { lines.isEmpty }

    var losesData: Bool { lines.contains(where: \.isDestructive) }

    /// The confirmation text before Save, one paragraph per line.
    var message: String {
        lines.map { "\($0.label): \($0.text)" }.joined(separator: "\n\n")
    }

    func line(for field: FieldDraft) -> Line? {
        lines.first { $0.fieldID == field.id }
    }

    /// Turning "Track Sets" off, which goes with no field.
    var splitLine: Line? {
        lines.first { $0.fieldID == nil }
    }

    // MARK: - Where the values go

    private struct Hit {
        let value: ValueRecord
        let entry: LoggedEntry
    }

    /// The filled values that go with a field, and those that are under one
    /// afterwards, by its key. One that is in neither stays as it was logged.
    private struct Hits {
        private(set) var gone: [String: [Hit]] = [:]
        private(set) var kept: [String: [Hit]] = [:]

        init(_ edit: FieldEdit, _ logged: [LoggedEntry]) {
            for entry in logged {
                let fit = edit.fit(entry.record)
                let moves = fit.sureMoves
                for set in entry.record.sets {
                    // A field takes one value a set, as in `ExerciseMerging.align`.
                    var taken = Set<String>()
                    for value in set.values where !value.isEmpty {
                        let id = LoggedFields.ID(value)
                        if let key = fit.dropped[id] {
                            gone[key, default: []].append(Hit(value: value, entry: entry))
                        } else if let key = moves[id], taken.insert(key).inserted {
                            kept[key, default: []].append(Hit(value: value, entry: entry))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Rules

    private static func impact(of field: FieldDraft, hits: Hits, trained: Set<UUID>) -> (String, Int)? {
        if field.isRemoved {
            guard let gone = hits.gone[field.key] else { return ("Will be deleted. Nothing logged it yet.", 0) }
            return ("Will be deleted, and with it \(CountFormat.text(gone.count, "logged value", "logged values")) in \(places(gone.map(\.entry))).", gone.count)
        }

        let arriving = hits.kept[field.key] ?? []
        if field.storedID == nil {
            // Logged under no field so far, and this is the one it was meant for.
            guard !trained.isEmpty || !arriving.isEmpty else { return ("New field.", 0) }
            let without = trained.subtracting(arriving.map(\.entry.workoutID)).count
            let taken = arriving.isEmpty ? "" : " Takes in \(CountFormat.text(arriving.count, "value", "values")) logged under this title."
            let empty = without == 0 ? "" : " Added empty to \(CountFormat.text(without, "logged workout", "logged workouts")) — nothing was measured there."
            return ("New.\(taken)\(empty)", 0)
        }

        guard let original = field.originalType, original != field.type else { return nil }

        let change = "\(original.displayName) → \(field.type.displayName)."
        guard !arriving.isEmpty else { return (change, 0) }
        let lost = arriving.filter { isCleared($0, as: field.type) }.count
        let converted = "\(change) \(CountFormat.text(arriving.count, "logged value", "logged values")) converted"
        guard lost > 0 else { return ("\(converted).", 0) }
        return ("\(converted), \(lost) of them cannot be read and will be cleared.", lost)
    }

    private static func isCleared(_ hit: Hit, as type: FieldType) -> Bool {
        let assistance = Assistance(rawValue: hit.entry.record.assistance) ?? .unassisted
        let converted = FieldValue.converting(
            textValue: hit.value.text, numberValue: hit.value.number,
            from: FieldType(rawValue: hit.value.type) ?? .number, to: assistance.loggedType(for: type)
        )
        return FieldValue.isEmpty(textValue: converted.textValue, numberValue: converted.numberValue)
    }

    /// Splits several sets into one entry each — nothing is lost, but it is
    /// worth saying.
    private static func split(_ logged: [LoggedEntry]) -> Line? {
        let several = logged.filter { $0.record.sets.count > 1 }
        guard !several.isEmpty else { return nil }
        let holds = Set(several.map(\.workoutID)).count == 1 ? "holds" : "hold"
        return Line(label: "No sets", text: "\(places(several)) \(holds) several sets of this exercise. Each set becomes an entry of its own, in the same order.")
    }

    /// "2 workouts and 1 template".
    private static func places(_ entries: [LoggedEntry]) -> String {
        let templates = Set(entries.filter(\.isInTemplate).map(\.workoutID)).count
        let workouts = Set(entries.filter { !$0.isInTemplate }.map(\.workoutID)).count
        return ListFormat.text([
            workouts > 0 ? CountFormat.text(workouts, "workout", "workouts") : nil,
            templates > 0 ? CountFormat.text(templates, "template", "templates") : nil,
        ].compactMap(\.self))
    }

    private static func title(_ label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled field" : trimmed
    }
}
