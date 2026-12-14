import Foundation

nonisolated extension DocumentMerge {
    /// The templates and workouts of one of the three documents, said the way
    /// the result says things.
    ///
    /// A merge of two exercises, a catalog that took an exercise over or
    /// renamed one: each of these touches every workout with that exercise.
    /// Done to all three documents alike, none of it is a difference between
    /// them — so it never looks like somebody's change, and never beats one.
    struct Normalizer {
        /// The own exercises and the catalog there are after the merge.
        let exercises: [SyncID: SyncDocument.Exercise]
        let catalog: [String: SyncDocument.CatalogExercise]
        let redirects: SyncDocument.Redirects
        /// The own exercises by name: where an entry goes whose catalog
        /// exercise the catalog let go.
        let ownByName: [String: SyncID]
        /// What an own exercise that is gone was called: in the base, or
        /// else on the server, or else here.
        let lastNames: [SyncID: String]

        init(result: SyncDocument, base: SyncDocument, own: SyncDocument, server: SyncDocument) {
            exercises = result.exercises
            catalog = result.catalog.exercises
            redirects = result.redirects
            var byName: [String: SyncID] = [:]
            for id in result.exercises.keys.sorted().reversed() {
                if let exercise = result.exercises[id] { byName[exercise.name.exerciseKey] = id }
            }
            ownByName = byName
            var names: [SyncID: String] = [:]
            for document in [own, server, base] {
                for (id, exercise) in document.exercises { names[id] = exercise.name }
            }
            lastNames = names
        }

        struct Sessions {
            var templates: [SyncID: SyncDocument.Template]
            var workouts: [SyncID: SyncDocument.Workout]
        }

        func sessions(of document: SyncDocument) throws -> Sessions {
            var sessions = Sessions(templates: document.templates, workouts: document.workouts)
            for id in document.templates.keys {
                guard var template = document.templates[id] else { continue }
                template.gym = template.gym.map { redirects.gyms[$0] ?? $0 }
                template.exercises = try template.exercises.map { try entry($0, in: document) }
                sessions.templates[id] = template
            }
            for id in document.workouts.keys {
                guard var workout = document.workouts[id] else { continue }
                workout.gym = workout.gym.map { redirects.gyms[$0] ?? $0 }
                workout.exercises = try workout.exercises.map { try entry($0, in: document) }
                sessions.workouts[id] = workout
            }
            return sessions
        }

        func entry(_ original: SyncDocument.Entry, in document: SyncDocument) throws -> SyncDocument.Entry {
            var entry = original
            entry.machine = entry.machine.map { redirects.machines[$0] ?? $0 }

            // An exercise that went into another: the entry is that one's
            // now, its values under the fields they were moved to. What it
            // was called is said again only if nobody knows the other one.
            var formerName: String?
            if case .own(let id) = entry.exercise, let redirect = redirects.exercises[id] {
                formerName = entry.name ?? document.exercises[id]?.name ?? lastNames[id]
                entry.exercise = redirect.into
                entry.name = nil
                var keys: [String: String] = [:]
                for move in redirect.fields {
                    if let to = move.to, keys[move.from] == nil { keys[move.from] = to }
                }
                if !keys.isEmpty {
                    for set in entry.sets.indices {
                        for value in entry.sets[set].values.indices {
                            if let key = keys[entry.sets[set].values[value].key] {
                                entry.sets[set].values[value].key = key
                            }
                        }
                    }
                }
            }

            switch entry.exercise {
            case .own(let id):
                if let exercise = exercises[id] {
                    // The exercise says its name; the entry says one only
                    // where it goes by another.
                    if entry.name == exercise.name { entry.name = nil }
                } else if entry.name == nil {
                    // The exercise is gone: the entry keeps what it was called.
                    guard let name = document.exercises[id]?.name ?? lastNames[id] ?? formerName else {
                        throw Problem.unnamedEntry(entry.id)
                    }
                    entry.name = name
                }
            case .catalog(let key):
                if let known = catalog[key] {
                    // What the catalog calls it today: a rename there is not
                    // a change to a hundred workouts.
                    entry.name = known.name
                } else {
                    // The catalog let it go. It is the user's own again if
                    // there is one of that name; else it keeps its name.
                    guard let name = entry.name ?? formerName else { throw Problem.unnamedEntry(entry.id) }
                    if let own = ownByName[name.exerciseKey] {
                        entry.exercise = .own(own)
                        entry.name = exercises[own]?.name == name ? nil : name
                    } else {
                        entry.name = name
                    }
                }
            }
            return entry
        }
    }
}
