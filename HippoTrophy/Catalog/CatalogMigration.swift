import Foundation

/// Which catalog exercise an own exercise could move to, and how its fields
/// would land there — the decisions behind the review of My Exercises.
///
/// Moving is a merge into the catalog exercise. A catalog exercise keeps its
/// fields, so an own exercise can move only where every one of its fields
/// finds a field of the same kind: no new fields, nothing dropped. Nor can a
/// two-sided exercise move into a one-sided one or back. Which one
/// it *is* stays the user's call; the names only rank the suggestions.
enum CatalogMigration {
    /// Whether an exercise is the one of the catalog: only where every field
    /// has its place there, and sets and sides are the same.
    enum Fit: Equatable {
        case fits(FieldMapping)
        /// Fields of the same kind under other titles: the user's to say.
        case maybe(FieldFit)
        case not(Misfit)
    }

    static func fit(of own: ExerciseRecord, into target: ExerciseRecord) -> Fit {
        if let kind = OwnExercises.misfitOfKind(own, target) { return .not(kind) }
        let fit = FieldFit(own.fields, into: target.fields)
        switch fit.verdict {
        case .fits: return .fits(FieldMapping(own.fields, fit))
        case .maybe: return .maybe(fit)
        case .doesNotFit:
            return .not(.fields(zip(own.fields, fit.places).filter { $0.1 == .nowhere }.map(\.0.label)))
        }
    }

    /// The way the own exercise's fields would map onto `target`, or nil when
    /// they cannot without adding a field. A field of the same title and kind
    /// is taken first, then any free one of the same kind: what the review
    /// proposes, and the user says yes to.
    static func mapping(from own: ExerciseRecord, into target: ExerciseRecord) -> FieldMapping? {
        switch fit(of: own, into: target) {
        case .fits(let mapping): return mapping
        case .not: return nil
        case .maybe(let fit):
            var mapping = FieldMapping(own.fields, fit)
            var taken = Set(mapping.keyRewrite.values)
            for (field, place) in zip(own.fields, fit.places) {
                guard case .maybe(let candidates) = place, let key = candidates.first(where: { !taken.contains($0) }) else { continue }
                taken.insert(key)
                mapping.destinations[field.key] = .field(targetKey: key)
            }
            return mapping
        }
    }

    /// The catalog exercises `own` could move to, best guess first: the ones
    /// sharing more words of the name ahead, then alphabetical. Only those it
    /// can move to without a new field are listed.
    static func targets(for own: ExerciseRecord, among catalog: [ExerciseRecord]) -> [ExerciseRecord] {
        let words = Self.words(own.name)
        let scored: [(record: ExerciseRecord, shared: Int)] = catalog
            .filter { mapping(from: own, into: $0) != nil }
            .map { (record: $0, shared: Self.words($0.name).intersection(words).count) }
        let sorted = scored.sorted { lhs, rhs in
            if lhs.shared != rhs.shared { return lhs.shared > rhs.shared }
            return lhs.record.name.localizedStandardCompare(rhs.record.name) == .orderedAscending
        }
        return sorted.map(\.record)
    }

    /// Whether the review asks about `own`: it can move somewhere. A
    /// suggestion is not needed — "Bankdrücken" shares no word with Barbell
    /// Bench Press, and the user can search, or keep it as theirs. What can
    /// move nowhere, Cardio or a field of its own, is not asked about.
    static func isOpen(_ own: ExerciseRecord, among catalog: [ExerciseRecord]) -> Bool {
        catalog.contains { mapping(from: own, into: $0) != nil }
    }

    /// The targets that share a word of the name — what is worth suggesting
    /// unasked; the review lists the rest under Others.
    static func suggestions(for own: ExerciseRecord, among catalog: [ExerciseRecord]) -> [ExerciseRecord] {
        let words = Self.words(own.name)
        return targets(for: own, among: catalog).filter { !Self.words($0.name).isDisjoint(with: words) }
    }

    /// A name's words, compared the way names are: case and surrounding space
    /// do not count. "Push-Up" is "push" and "up".
    static func words(_ name: String) -> Set<String> {
        Set(name.exerciseKey.split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }
}

/// The own exercises the user chose to keep in the review, so it does not
/// bring them up again. Stored as one string of ids in the user defaults:
/// it is a preference about the review, not data about training, and is not
/// in a backup.
nonisolated struct KeptOwnExercises: Equatable {
    var ids: Set<UUID>

    init(stored: String) {
        ids = Set(stored.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    var stored: String {
        ids.map(\.uuidString).sorted().joined(separator: ",")
    }
}
