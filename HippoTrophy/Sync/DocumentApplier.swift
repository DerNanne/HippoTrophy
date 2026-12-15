import Foundation
import SwiftData

/// Writes a document into the store, so that `DocumentReader` reads it back.
///
/// In place: a workout stays the object it is, and its entries and sets are
/// found by their ids, changed, made or deleted. The watch addresses a set by
/// its id, and a page that shows a workout keeps showing it.
///
/// Only what differs: a record that is the same in `target` as in `current`
/// is not looked at. `current` is what the sync takes the device to hold, not
/// a fresh reading — a record the store spells its own way is then not
/// written again with every run.
///
/// What it leaves alone: the catalog (the app's own, by build), where an id
/// went and the stamps (the sync's own).
///
/// Not saved: the caller saves. There is no way back from here: after a
/// `rollback()`, SwiftData leaves what was inserted hanging on the objects it
/// was added to, and ends the app when somebody reads it. So what can fail is
/// looked at before — `photosNeeded`, and `check` in here.
@MainActor
struct DocumentApplier {
    enum Problem: Error, Equatable {
        /// An entry that says no name, of an exercise nobody here knows. The
        /// store would have to make one up.
        case unnamedEntry(SyncID)
    }

    struct Report: Equatable {
        /// Photos the document names whose bytes were not at hand. Their
        /// records stand with the picture they had, or none: the store now
        /// says something else than the document, until it is applied again
        /// with the bytes. Whoever gets them first has none — see
        /// `photosNeeded`.
        var awaitedPhotos: Set<String> = []
        /// Settings for catalog exercises this app does not have: it is an
        /// older build than the one that wrote them.
        var unknownCatalogKeys: Set<String> = []
    }

    /// - Parameters:
    ///   - calendar: where a planned day begins — see `SyncDay`.
    ///   - photos: the bytes of a photo by its hash, nil where they are not
    ///     at hand.
    static func apply(
        _ target: SyncDocument,
        from current: SyncDocument,
        in context: ModelContext,
        calendar: Calendar = .current,
        photos: (String) -> Data? = { _ in nil }
    ) throws -> Report {
        var applier = try DocumentApplier(target: target, current: current, context: context, calendar: calendar)
        // Before anything is touched: a document that cannot be written
        // leaves the store as it is.
        try applier.check()
        // Machines before the gyms they stand in, both before the workouts
        // done there; exercises before the entries named after them.
        applier.applyMachines(photos)
        applier.applyGyms()
        applier.applyExercises(photos)
        applier.applyCatalogSettings(photos)
        applier.applySessions()
        applier.applyMeasurements()
        applier.applyTemplateOrder()
        applier.renameEntries()
        return applier.report
    }

    /// The photos an `apply` will ask for: named by a record that differs,
    /// and not the picture that record has here. Whoever applies gets them
    /// first. The store cannot say "a photo, not here yet": a record applied
    /// without its bytes reads as having the old picture, or none, and the
    /// next change made to it here would say so to every other device.
    static func photosNeeded(for target: SyncDocument, from current: SyncDocument, in context: ModelContext) throws -> Set<String> {
        let applier = try DocumentApplier(target: target, current: current, context: context, calendar: .current)
        var needed: Set<String> = []
        func note(_ photo: SyncDocument.Photo?, on holder: (any PhotoHolder)?) {
            guard let photo else { return }
            if let stored = holder?.storedPhoto, DocumentReader.photo(stored.data, framing: .centered).hash == photo.hash { return }
            needed.insert(photo.hash)
        }
        for (id, record) in target.machines where current.machines[id] != record {
            note(record.photo, on: applier.machines[id.uuid])
        }
        for (id, record) in target.exercises where current.exercises[id] != record {
            note(record.photo, on: applier.own[id.uuid])
        }
        for (key, setting) in target.catalogSettings where current.catalogSettings[key] != setting {
            guard let definition = applier.catalog[key] else { continue }
            note(setting.photo, on: definition)
        }
        return needed
    }

    let target: SyncDocument
    let current: SyncDocument
    let context: ModelContext
    let calendar: Calendar
    var report = Report()

    // The store, as it was fetched once. What is deleted here leaves these
    // tables too: until the save, a fetch may still hand it out.
    var machines: [UUID: Machine]
    var gyms: [UUID: Gym]
    var sessions: [UUID: WorkoutSession]
    /// The user's own exercises.
    var own: [UUID: ExerciseDefinition]
    var catalog: [String: ExerciseDefinition]
    private var takenIDs: Set<UUID>
    private var nextExerciseIndex: Int
    /// Own exercises that are called something else now, or are new here.
    private var renamed: [UUID: String] = [:]

    private init(target: SyncDocument, current: SyncDocument, context: ModelContext, calendar: Calendar) throws {
        self.target = target
        self.current = current
        self.context = context
        self.calendar = calendar
        func table<Object>(_ objects: [Object], _ id: (Object) -> UUID) -> [UUID: Object] {
            Dictionary(objects.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        }
        machines = table(try context.fetch(FetchDescriptor<Machine>()), \.id)
        gyms = table(try context.fetch(FetchDescriptor<Gym>()), \.id)
        sessions = table(try context.fetch(FetchDescriptor<WorkoutSession>()), \.id)
        let definitions = try context.fetch(FetchDescriptor<ExerciseDefinition>())
        own = table(definitions.filter { !$0.isCatalog }, \.id)
        catalog = Dictionary(
            definitions.compactMap { definition in definition.catalogKey.map { ($0, definition) } }, uniquingKeysWith: { first, _ in first }
        )
        takenIDs = Set(definitions.map(\.id))
        nextExerciseIndex = (definitions.map(\.orderIndex).max() ?? -1) + 1
    }

    /// Writes only where the value is another: an object nothing changed on
    /// is not saved, and no page showing it draws again.
    func put<Object: AnyObject, Value: Equatable>(_ value: Value, _ keyPath: ReferenceWritableKeyPath<Object, Value>, on object: Object) {
        if object[keyPath: keyPath] != value {
            object[keyPath: keyPath] = value
        }
    }

    // MARK: Before anything is touched

    private func check() throws {
        let changed = target.templates.filter { current.templates[$0.key] != $0.value }.values.flatMap(\.exercises)
            + target.workouts.filter { current.workouts[$0.key] != $0.value }.values.flatMap(\.exercises)
        for entry in changed where name(of: entry) == nil {
            throw Problem.unnamedEntry(entry.id)
        }
    }

    /// What an entry is called: what it says itself, or else what its
    /// exercise is called.
    func name(of entry: SyncDocument.Entry) -> String? {
        if let name = entry.name { return name }
        switch entry.exercise {
        case .own(let id): return target.exercises[id]?.name
        case .catalog(let key): return catalog[key]?.name
        }
    }

    // MARK: Machines and gyms

    private mutating func applyMachines(_ photos: (String) -> Data?) {
        guard target.machines != current.machines else { return }
        for id in current.machines.keys where target.machines[id] == nil {
            guard let machine = machines.removeValue(forKey: id.uuid) else { continue }
            // What was done at it stays, without it.
            for entry in machine.entries {
                entry.machine = nil
            }
            for gym in machine.gyms {
                gym.machines.removeAll { $0.id == machine.id }
            }
            context.delete(machine)
        }
        for (id, record) in target.machines where current.machines[id] != record {
            let machine: Machine
            if let found = machines[id.uuid] {
                machine = found
            } else {
                machine = Machine(name: record.name)
                machine.id = id.uuid
                context.insert(machine)
                machines[id.uuid] = machine
            }
            put(record.name, \.name, on: machine)
            show(record.photo, on: machine, photos)
        }
    }

    private mutating func applyGyms() {
        guard target.gyms != current.gyms else { return }
        for id in current.gyms.keys where target.gyms[id] == nil {
            guard let gym = gyms.removeValue(forKey: id.uuid) else { continue }
            // What was trained there stays, without it.
            for workout in gym.workouts {
                workout.gym = nil
            }
            context.delete(gym)
        }
        for (id, record) in target.gyms where current.gyms[id] != record {
            let gym: Gym
            if let found = gyms[id.uuid] {
                gym = found
            } else {
                gym = Gym(name: record.name)
                gym.id = id.uuid
                context.insert(gym)
                gyms[id.uuid] = gym
            }
            put(record.name, \.name, on: gym)
            // A machine that is not there stands in no gym.
            let standing = record.machines.compactMap { machines[$0.uuid] }
            if Set(gym.machines.map(\.id)) != Set(standing.map(\.id)) {
                gym.machines = standing
            }
        }
    }

    // MARK: Exercises

    private mutating func applyExercises(_ photos: (String) -> Data?) {
        guard target.exercises != current.exercises else { return }
        for id in current.exercises.keys where target.exercises[id] == nil {
            // Its entries stay, with what was logged and under their name.
            guard let definition = own.removeValue(forKey: id.uuid) else { continue }
            takenIDs.remove(id.uuid)
            context.delete(definition)
        }
        // In one order, whatever order a table hands them out in.
        for (id, record) in target.exercises.sorted(by: { $0.key < $1.key }) where current.exercises[id] != record {
            let definition: ExerciseDefinition
            if let found = own[id.uuid] {
                definition = found
                if found.name != record.name { renamed[id.uuid] = record.name }
            } else if takenIDs.contains(id.uuid) {
                // A catalog exercise here: the catalog adopted it on this
                // device already. That is the catalog's to settle.
                continue
            } else {
                definition = ExerciseDefinition(name: record.name, orderIndex: nextExerciseIndex)
                definition.id = id.uuid
                nextExerciseIndex += 1
                context.insert(definition)
                own[id.uuid] = definition
                takenIDs.insert(id.uuid)
                // One that is back: the entries logged with it are its own again.
                renamed[id.uuid] = record.name
            }
            put(record.name, \.name, on: definition)
            put(record.category, \.categoryName, on: definition)
            put(record.muscleGroupNames, \.muscleGroupNames, on: definition)
            put(record.secondaryMuscleGroupNames, \.secondaryMuscleGroupNames, on: definition)
            put(record.tracksSets, \.tracksSets, on: definition)
            let sides = ExerciseSides(rawValue: record.sides) ?? .both
            if definition.sides != sides {
                definition.sides = sides
            }
            put(record.offersAssistance, \.offersAssistance, on: definition)
            put(record.restSeconds, \.restSeconds, on: definition)
            write(record.fields, onto: definition)
            show(record.photo, on: definition, photos)
        }
    }

    /// The fields in place, by their keys. The values logged under them are
    /// part of their workouts and are not touched from here.
    private func write(_ fields: [SyncDocument.Field], onto definition: ExerciseDefinition) {
        var stored = Pool(definition.fields, by: \.key)
        for (index, field) in fields.enumerated() {
            if let found = stored.take(field.key) {
                put(field.label, \.label, on: found)
                put(field.type, \.typeRawValue, on: found)
                put(index, \.orderIndex, on: found)
            } else {
                let made = FieldDefinition(key: field.key, label: field.label, typeRawValue: field.type, orderIndex: index, definition: definition)
                context.insert(made)
                definition.fields.append(made)
            }
        }
        for field in stored.rest {
            definition.fields.removeAll { $0 === field }
            context.delete(field)
        }
    }

    private mutating func applyCatalogSettings(_ photos: (String) -> Data?) {
        guard target.catalogSettings != current.catalogSettings else { return }
        let keys = Set(target.catalogSettings.keys).union(current.catalogSettings.keys)
        for key in keys where target.catalogSettings[key] != current.catalogSettings[key] {
            guard let definition = catalog[key] else {
                if target.catalogSettings[key] != nil { report.unknownCatalogKeys.insert(key) }
                continue
            }
            let setting = target.catalogSettings[key]
            put(setting?.restSeconds, \.restSeconds, on: definition)
            show(setting?.photo, on: definition, photos)
        }
    }

    /// An own exercise's name is said once, on the exercise; the store says
    /// it on every entry, where `ExerciseIdentity` reads it. So a rename
    /// reaches the entries — all but those the document names otherwise.
    private func renameEntries() {
        guard !renamed.isEmpty else { return }
        var saidByTheEntry: [UUID: String] = [:]
        for entry in target.templates.values.flatMap(\.exercises) + target.workouts.values.flatMap(\.exercises) {
            if let name = entry.name { saidByTheEntry[entry.id.uuid] = name }
        }
        for entry in sessions.values.flatMap(\.exercises) where entry.catalogKey == nil {
            guard let name = renamed[entry.definitionID] else { continue }
            put(saidByTheEntry[entry.id] ?? name, \.name, on: entry)
        }
    }

    // MARK: Photos

    /// The photo the document names, on an exercise or a machine. The same
    /// picture framed anew keeps its bytes; another one needs them, and waits
    /// with the old picture where they are not at hand.
    private mutating func show(_ photo: SyncDocument.Photo?, on holder: some PhotoHolder, _ photos: (String) -> Data?) {
        let stored = holder.storedPhoto
        guard stored.map({ DocumentReader.photo($0.data, framing: $0.framing) }) != photo else { return }
        guard let photo else {
            holder.setPhoto(nil, framing: .centered, in: context)
            return
        }
        let framing = photo.framing.map { PhotoFraming(x: $0.x, y: $0.y, zoom: $0.zoom) } ?? .centered
        if let stored, DocumentReader.photo(stored.data, framing: .centered).hash == photo.hash {
            holder.setPhoto(stored.data, framing: framing, in: context)
        } else if let data = photos(photo.hash), DocumentReader.photo(data, framing: .centered).hash == photo.hash {
            // Only bytes that are the photo named: a wrong picture under an
            // exercise would go on to every device.
            holder.setPhoto(data, framing: framing, in: context)
        } else {
            report.awaitedPhotos.insert(photo.hash)
        }
    }
}

/// What has a photo of the user's: an exercise, a machine.
@MainActor
protocol PhotoHolder: AnyObject {
    var storedPhoto: (data: Data, framing: PhotoFraming)? { get }
    func setPhoto(_ data: Data?, framing: PhotoFraming, in context: ModelContext)
}

extension ExerciseDefinition: PhotoHolder {
    /// The one in the store, also where a catalog exercise keeps it unseen.
    var storedPhoto: (data: Data, framing: PhotoFraming)? {
        photo.map { ($0.data, $0.framing) }
    }
}

extension Machine: PhotoHolder {
    var storedPhoto: (data: Data, framing: PhotoFraming)? {
        photo.map { ($0.data, $0.framing) }
    }
}

extension DocumentApplier {
    /// Objects of the store, to be matched with what a document lists: each
    /// is taken once, by its key, and what nobody took is to be deleted.
    struct Pool<Key: Hashable, Object: AnyObject> {
        private var byKey: [Key: [Object]] = [:]

        init(_ objects: [Object], by key: (Object) -> Key) {
            for object in objects {
                byKey[key(object), default: []].append(object)
            }
        }

        mutating func take(_ key: Key) -> Object? {
            guard var objects = byKey[key], !objects.isEmpty else { return nil }
            let first = objects.removeFirst()
            byKey[key] = objects
            return first
        }

        var rest: [Object] {
            byKey.values.flatMap { $0 }
        }
    }
}
