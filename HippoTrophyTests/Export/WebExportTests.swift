import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// What HippoTrophy Web, the web app, takes from this app instead of
/// drawing or counting it a second time: the body outlines of the heat map,
/// the backup an iPhone holding `CoverageBackup.json` would upload, the
/// document the same iPhone would share with its other devices, and what
/// the app makes of it — each workout's sets,
/// the sets a day, the sets per muscle for every period, the progress of
/// every exercise. The web app tests its own reading and counting against
/// `export/`, so the two cannot drift apart unnoticed.
///
/// `exportIsCurrent` goes red when the app counts or draws differently from
/// the files. Then the change is meant or it is not; if it is, write the
/// files anew and take them over into the web app:
///
///     TEST_RUNNER_WRITE_WEB_EXPORT=1 xcodebuild test … \
///         '-only-testing:HippoTrophyTests/WebExportTests/writeTheExport()'
@MainActor
struct WebExportTests {
    static var folder: URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent() // Export
            .deletingLastPathComponent() // HippoTrophyTests
            .deletingLastPathComponent() // the repository
            .appending(path: "export", directoryHint: .isDirectory)
    }

    @Test func exportIsCurrent() throws {
        for (name, data) in try WebExport.files() {
            let written = try Data(contentsOf: Self.folder.appending(path: name))
            #expect(
                written == data,
                "export/\(name) is not what the app makes of it now. If that is meant, write it anew — see WebExportTests."
            )
        }
    }

    /// A case that is gone must not stay behind as a file the web app goes
    /// on merging.
    @Test func everyMergeFileIsACase() throws {
        let folder = Self.folder.appending(path: WebExport.mergeFolder, directoryHint: .isDirectory)
        let written = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }
        #expect(written.sorted() == DocumentMergeCases.all.map(\.fileName).sorted())
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["WRITE_WEB_EXPORT"] != nil))
    func writeTheExport() throws {
        let merges = Self.folder.appending(path: WebExport.mergeFolder, directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: merges)
        try FileManager.default.createDirectory(at: merges, withIntermediateDirectories: true)
        for (name, data) in try WebExport.files() {
            try data.write(to: Self.folder.appending(path: name))
        }
    }

    /// The outlines are the ones the app draws: every muscle of every
    /// figure is there, mirrored, and nothing else.
    @Test func outlinesCarryEveryFigureAndMuscle() throws {
        let outlines = WebExport.outlines()
        #expect(outlines.width == 200 && outlines.height == 440)
        #expect(outlines.figures.count == BodyFigure.allCases.count * BodySide.allCases.count)
        for figure in outlines.figures {
            let outline = BodyOutline.of(try #require(BodyFigure(rawValue: figure.figure)), figure.side == "front" ? .front : .back)
            #expect(figure.muscles.count == outline.muscles.count)
            #expect(figure.muscles.allSatisfy { $0.d.hasPrefix("M") && $0.d.hasSuffix("Z") })
        }
    }

    /// The counting starts from what the app shows: the busiest day is the
    /// sum of its workouts, and every period's start is before `now`.
    @Test func expectationsAddUp() throws {
        let expected = try WebExport.expected(in: WebExport.store())
        let byDay = Dictionary(grouping: expected.workouts, by: \.day).mapValues { $0.reduce(0) { $0 + $1.setCount } }
        #expect(expected.activity.map(\.sets) == expected.activity.map { byDay[$0.day] ?? -1 })
        #expect(expected.heat.count == HeatMapPeriod.allCases.count * 2)
        #expect(expected.progress.contains { !$0.metrics.isEmpty })
    }
}

// MARK: - What is written

/// The export, apart from the test that compares or writes it.
@MainActor
enum WebExport {
    /// The moment the expectations are counted at: the time
    /// `CoverageBackup.json` was exported, two days after its last workout.
    static let now = ISO8601DateFormatter().date(from: "2026-10-03T12:00:00Z")!

    /// UTC, weeks from Monday: a day is the same day wherever the test runs,
    /// and the web app counts with the same calendar.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    static func files() throws -> [(String, Data)] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let context = try store()
        return [
            ("outlines.json", try encoder.encode(outlines()) + Data("\n".utf8)),
            ("coverage-backup.json", try BackupCoding.encoder.encode(BackupExporter.everything(in: context, at: now).file) + Data("\n".utf8)),
            ("coverage-expected.json", try encoder.encode(expected(in: context)) + Data("\n".utf8)),
            // The same store as the document the devices share (sync format 3): what the web app
            // has to turn into the backup beside it, to show and count as before.
            ("coverage-document.json", try encoder.encode(document(in: context)) + Data("\n".utf8)),
            // The templates, workouts, own exercises and gyms as the sync format carries them: what
            // the web app has to make of the backup's for a change's `base` to match
            // this app's.
            ("coverage-sync-templates.json", try encoder.encode(InboxApplier.state(in: context).inOrder) + Data("\n".utf8)),
            ("coverage-sync-workouts.json", try encoder.encode(InboxApplier.state(in: context).workoutsByDate) + Data("\n".utf8)),
            ("coverage-sync-exercises.json", try encoder.encode(InboxApplier.state(in: context).exercises.values.sorted { $0.name < $1.name }) + Data("\n".utf8)),
            ("coverage-sync-gyms.json", try encoder.encode(InboxApplier.state(in: context).gyms.values.sorted { $0.name < $1.name }) + Data("\n".utf8)),
            ("coverage-timed-sets.json", try encoder.encode(timedSets(in: context)) + Data("\n".utf8)),
            ("planned-expiry.json", try encoder.encode(plannedExpiry()) + Data("\n".utf8)),
            ("coverage-sync-merges.json", try encoder.encode(merges(on: InboxApplier.state(in: context))) + Data("\n".utf8)),
            ("coverage-document-merges.json", try encoder.encode(documentMerges()) + Data("\n".utf8)),
            ("coverage-document-imports.json", try encoder.encode(documentImports()) + Data("\n".utf8)),
        ] + (try mergeCases(encoder))
    }

    /// Two versions of a document and the one both began with, and what the
    /// app makes of them: a file a case, which the web app has to bring to
    /// the same end.
    static let mergeFolder = "merge"

    static func mergeCases(_ encoder: JSONEncoder) throws -> [(String, Data)] {
        try DocumentMergeCases.all.map { item in
            ("\(mergeFolder)/\(item.fileName)", try encoder.encode(DocumentMergeCases.file(item)) + Data("\n".utf8))
        }
    }

    // MARK: What the web app does to a document itself

    /// A set timed with the clock, with another duration in its field, or
    /// none: the heart rate it then says, and the one its clock notes for
    /// itself. `typed` is a heart rate somebody had put in by hand.
    struct TimedSetCase: Encodable {
        let workout: UUID
        let set: UUID
        let seconds: Int?
        let typed: Int?
        let heartRate: Int?
        let noted: Int?
    }

    /// Every timed set of the store with a range of durations: within its
    /// pause and past it, and longer than anything was measured. Worked out
    /// on values: the store stays as it is.
    static func timedSets(in context: ModelContext) throws -> [TimedSetCase] {
        let sets = try context.fetch(FetchDescriptor<SetEntry>()).filter { $0.timing != nil }.sorted { $0.id.uuidString < $1.id.uuidString }
        return try sets.flatMap { set in
            let session = try #require(set.exercise?.session)
            let durations: [(Int?, Int?)] = [5, 30, 60, 61, 75, 100, 145, 200, 240, 600].map { ($0, nil) } + [(nil, nil), (30, 99)]
            return durations.map { seconds, typed in
                var timed = set.clocked
                timed.seconds = seconds
                if let typed { timed.heartRate = typed }
                timed.measure(session.heartRate)
                return TimedSetCase(
                    workout: session.id, set: set.id, seconds: seconds, typed: typed,
                    heartRate: timed.heartRate, noted: timed.timing?.heartRate
                )
            }
        }
    }

    /// A planned workout on some day: when it went to Recently Deleted, if
    /// it did.
    struct ExpiryCase: Encodable {
        let plannedFor: String
        let today: String
        let deletedAt: Date?
    }

    static func plannedExpiry() throws -> [ExpiryCase] {
        try [
            ("2026-10-03", "2026-10-02"), ("2026-10-03", "2026-10-03"), ("2026-10-03", "2026-10-09"), ("2026-10-03", "2026-10-10"),
            ("2026-10-03", "2026-12-24"), ("2026-10-27", "2026-11-02"), ("2026-10-27", "2026-11-03"), ("2026-12-28", "2027-01-04"),
            ("2028-02-25", "2028-03-02"), ("2028-02-25", "2028-03-03"),
        ].map { plannedFor, today in
            func start(_ day: String) throws -> Date { try #require(ISO8601DateFormatter().date(from: day + "T00:00:00Z")) }
            let template = WorkoutSession(name: "Legs", date: try start(plannedFor), notes: "")
            template.isTemplate = true
            template.plannedFor = try start(plannedFor)
            let now = try start(today).addingTimeInterval(8 * 3600)
            let isOver = !PlannedWorkouts.expired(on: TemplateShelf([template]), at: now, calendar: calendar).isEmpty
            return ExpiryCase(plannedFor: plannedFor, today: today, deletedAt: isOver ? PlannedWorkouts.expiry(of: try start(plannedFor), calendar: calendar) : nil)
        }
    }

    // MARK: Merges

    /// One merge from the web app and what it leaves: the own exercises, templates
    /// and workouts afterwards, as the web app has to foresee them.
    struct Merge: Encodable {
        let operation: SyncOperation
        let exercises: [SyncExercise]
        let templates: [SyncTemplate]
        let workouts: [SyncWorkout]
    }

    /// Into a catalog exercise of the same name, into an own exercise with a
    /// field more, and into one that takes a field over: each from the
    /// backup as it is, with the mapping the iPhone would suggest.
    static let mergeCases: [(source: String, target: String, catalogKey: String?)] = [
        ("Push-Up", "Push-Up", "push-up"),
        ("Leg Extension", "Rückenstrecker", nil),
        ("Dead Hang", "Nordic Curl", nil),
    ]

    static func mergeOperation(_ source: String, into target: String, catalogKey: String?, on state: InboxState) throws -> SyncOperation {
        let base = try #require(state.ownExercise(named: source).flatMap { state.exercises[$0] })
        let into = try #require(catalogKey.map { state.catalog[$0] } ?? state.ownExercise(named: target).flatMap { state.exercises[$0] })
        let mapping = FieldMapping.suggested(from: base.record(), into: into.record(catalogKey: catalogKey))
        let moves = base.fields.map { field -> SyncFieldMove in
            if case .field(let key) = mapping.destinations[field.key] { return SyncFieldMove(from: field.key, to: key) }
            return SyncFieldMove(from: field.key, to: nil)
        }
        return .mergeExercise(base: base, into: SyncMergeTarget(catalogKey: catalogKey, exercise: into), fields: moves)
    }

    static func merges(on state: InboxState) throws -> [Merge] {
        try mergeCases.map { source, target, catalogKey in
            let operation = try mergeOperation(source, into: target, catalogKey: catalogKey, on: state)
            let file = InboxPlanner.File(name: "1.json", content: .success(InboxFile(syncFormat: SyncFormat.current, createdAt: now, operations: [operation])))
            let result = InboxPlanner.plan([file], on: state).result
            return Merge(
                operation: operation,
                exercises: result.exercises.values.sorted { $0.name < $1.name },
                templates: result.inOrder,
                workouts: result.workoutsByDate
            )
        }
    }

    /// The same on the document: a merge in the store as the iPhone makes it,
    /// and what `DocumentReader` then reads otherwise than before. The web app
    /// writes it into the document itself.
    struct DocumentMergeCase: Encodable {
        let operation: SyncOperation
        /// All own exercises, the first one gone.
        let exercises: [SyncID: SyncDocument.Exercise]
        /// Those that are not as in `coverage-document.json`.
        let templates: [SyncID: SyncDocument.Template]
        let workouts: [SyncID: SyncDocument.Workout]
    }

    static func documentMerges() throws -> [DocumentMergeCase] {
        // The last one has a photo, which goes to a target without one, and
        // fields whose keys are taken there.
        try (mergeCases + [("Bouldering", "Foam Rolling", nil)]).map { sourceName, targetName, catalogKey in
            let context = try store()
            let before = try document(in: context)
            let operation = try mergeOperation(sourceName, into: targetName, catalogKey: catalogKey, on: InboxApplier.state(in: context))
            let definitions = try context.fetch(FetchDescriptor<ExerciseDefinition>())
            let source = try #require(definitions.first { !$0.isCatalog && $0.name == sourceName })
            let target = try #require(definitions.first { $0.catalogKey == catalogKey && (catalogKey != nil || $0.name == targetName) })
            let mapping = FieldMapping.suggested(from: BackupExporter.record(source), into: BackupExporter.record(target))
            try ExerciseMerging.merge(source, into: target, mapping: mapping, in: context)
            try context.save()
            let after = try document(in: context)
            return DocumentMergeCase(
                operation: operation, exercises: after.exercises,
                templates: after.templates.filter { before.templates[$0.key] != $0.value },
                workouts: after.workouts.filter { before.workouts[$0.key] != $0.value }
            )
        }
    }

    // MARK: An import into what is there

    /// `coverage-backup.json`, with its photos, brought into a store that has
    /// some of its names already, and into an empty one: the document before
    /// and after. The catalog is left out, it is the one of
    /// `coverage-document.json`; and the ids are not to be compared, an
    /// import makes its own.
    struct DocumentImport: Encodable {
        /// Whether the file's exercises came along. Without them, an entry
        /// that finds no exercise of its name gets one made from its first set.
        let withExercises: Bool
        /// The backup where it is another one: `OddImport`.
        var file: BackupFile?
        let before: SyncDocument
        let after: SyncDocument
    }

    static func documentImports() throws -> [DocumentImport] {
        [
            try documentImport(over: alreadyThere),
            try documentImport(withExercises: false, over: alreadyThere),
            try documentImport { _ in nil },
            try documentImport(of: BackupPackage(file: OddImport.file)) { _ in OddImport.before },
        ]
    }

    /// `over` says what is there first, by the file that comes.
    private static func documentImport(
        of odd: BackupPackage? = nil, withExercises: Bool = true, over there: (BackupFile) throws -> BackupFile?
    ) throws -> DocumentImport {
        let context = ModelContext(try ModelContainer(
            for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        ))
        try CatalogSync.run(in: context)
        let package = try odd ?? BackupExporter.everything(in: store(), at: now)
        if let first = try there(package.file) { try bring(first, photos: package.photos, into: context) }
        if odd != nil { try OddImport.rename(in: context) }
        let before = try documentWithoutCatalog(in: context)
        var file = package.file
        if !withExercises { file.exercises = nil }
        try bring(file, photos: package.photos, into: context)
        return DocumentImport(
            withExercises: withExercises, file: odd?.file, before: before, after: try documentWithoutCatalog(in: context)
        )
    }

    private static func documentWithoutCatalog(in context: ModelContext) throws -> SyncDocument {
        try giveFixedIDs(in: context)
        try context.save()
        var document = try document(in: context)
        document.catalog = SyncDocument.Catalog()
        return document
    }

    /// What of the file is there before it comes: one workout and one
    /// template, changed since; a gym with one of its machines and one of its
    /// own; and exercises of its names that log the same under other keys,
    /// something else, or the same without its photo.
    private static func alreadyThere(from file: BackupFile) throws -> BackupFile {
        func exercise(_ name: String, _ change: (inout ExerciseRecord) -> Void) throws -> ExerciseRecord {
            var record = try #require(file.exercises?.first { $0.name == name && $0.catalogKey == nil })
            change(&record)
            return record
        }
        var workout = try #require(file.workouts?.first)
        workout.notes = "Changed since."
        workout.exercises = []
        var template = try #require(file.templates?.first { $0.deletedAt == nil && $0.plannedFor == nil })
        template.name = "Changed since"
        template.exercises = []
        template.gym = nil
        workout.gym = nil
        let gym = try #require(file.gyms?.first { $0.machines.count > 1 })
        return BackupFile(
            exportedAt: file.exportedAt,
            exercises: [
                try exercise("Rückenstrecker") { record in
                    record.name = "RÜCKENSTRECKER"
                    record.category = "Mobility"
                    record.restSeconds = nil
                    record.fields = [
                        FieldRecord(key: "f7", label: "Tempo", type: "text"),
                        FieldRecord(key: "f8", label: "reps", type: "reps"),
                        FieldRecord(key: "f9", label: "Weight", type: "weight"),
                    ]
                },
                try exercise("Rowing Erg") { record in
                    record.fields = [FieldRecord(key: "f1", label: "Laps", type: "number")]
                },
                try exercise("Bouldering") { record in
                    record.photo = nil
                    record.photoFraming = nil
                },
                try exercise("Couch Stretch") { $0.restSeconds = nil },
            ],
            workouts: [workout], templates: [template],
            gyms: [GymRecord(name: gym.name.uppercased(), machines: [gym.machines[0], "Sled"])],
            machines: [MachineRecord(name: gym.machines[0]), MachineRecord(name: "Sled"), MachineRecord(name: "Leg Extension Black")]
        )
    }

    private static func bring(_ file: BackupFile, photos: [String: Data], into context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<ExerciseDefinition>(sortBy: [SortDescriptor(\.orderIndex)]))
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        let plan = ImportPlanner.plan(
            file: file, existing: existing.map { ImportPlanner.Existing(id: $0.id, record: BackupExporter.record($0)) },
            knownWorkoutIDs: Set(sessions.filter { !$0.isTemplate }.map(\.id)), knownTemplateIDs: Set(sessions.filter(\.isTemplate).map(\.id))
        )
        _ = BackupImporter(context: context).apply(plan, decisions: ImportDecisions(), selection: ImportSelection(), photos: photos)
        try context.save()
    }

    /// `CoverageBackup.json` brought in as the app brings in any backup. Its
    /// export, `coverage-backup.json`, is what an iPhone holding it would
    /// upload: the file the web app reads, catalog exercises settled.
    static func store() throws -> ModelContext {
        let context = ModelContext(try ModelContainer(
            for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        ))
        try CoverageBackup.importFile(CoverageBackup.read(), into: context)
        try CatalogSync.run(in: context)
        try giveFixedIDs(in: context)
        try context.save()
        return context
    }

    // MARK: Document

    /// The build the document's catalog section says it was written by. A
    /// number of its own, or the file would change with every release.
    static let build = 1

    static func document(in context: ModelContext) throws -> SyncDocument {
        try DocumentReader.read(context, build: build, calendar: calendar)
    }

    /// Numbers what an import numbers at random — own exercises, machines,
    /// gyms, entries, sets, supersets — in a fixed order instead, so the
    /// document read from this store is the same file on every run. The
    /// first group of an id says the kind, the last counts. Templates and
    /// workouts keep the ids the file gives them.
    static func giveFixedIDs(in context: ModelContext) throws {
        func id(_ kind: Int, _ number: Int) -> UUID {
            UUID(uuidString: String(format: "%08X-0000-4000-8000-%012X", kind, number))!
        }
        var exercises: [UUID: UUID] = [:]
        let own = try context.fetch(FetchDescriptor<ExerciseDefinition>())
            .filter { !$0.isCatalog }
            .sorted { ($0.orderIndex, $0.name) < ($1.orderIndex, $1.name) }
        for (index, definition) in own.enumerated() {
            exercises[definition.id] = id(1, index + 1)
            definition.id = id(1, index + 1)
        }
        for (index, machine) in try context.fetch(FetchDescriptor<Machine>()).sorted(by: { $0.name < $1.name }).enumerated() {
            machine.id = id(2, index + 1)
        }
        for (index, gym) in try context.fetch(FetchDescriptor<Gym>()).sorted(by: { $0.name < $1.name }).enumerated() {
            gym.id = id(3, index + 1)
        }

        var entries = 0, sets = 0
        var supersets: [UUID: UUID] = [:]
        // Of entries whose own exercise is no longer there.
        var gone: [UUID: UUID] = [:]
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>()).sorted { $0.id.uuidString < $1.id.uuidString }
        for session in sessions {
            for entry in session.exercises.sorted(by: { $0.orderIndex < $1.orderIndex }) {
                entries += 1
                entry.id = id(4, entries)
                if entry.catalogKey == nil {
                    let fixed = exercises[entry.definitionID] ?? gone[entry.definitionID] ?? id(7, gone.count + 1)
                    if exercises[entry.definitionID] == nil { gone[entry.definitionID] = fixed }
                    entry.definitionID = fixed
                }
                if let old = entry.supersetID {
                    let fixed = supersets[old] ?? id(6, supersets.count + 1)
                    supersets[old] = fixed
                    entry.supersetID = fixed
                }
                for set in entry.sortedSets {
                    sets += 1
                    set.id = id(5, sets)
                }
            }
        }
    }

    // MARK: Outlines

    struct Outlines: Encodable {
        let width: Double
        let height: Double
        let figures: [Figure]
    }

    struct Figure: Encodable {
        let figure: String
        let side: String
        /// Drawn first, then `body`, then the muscles, then `hair`.
        let hairBehind: String?
        let body: [String]
        let muscles: [Muscle]
        let hair: String
    }

    struct Muscle: Encodable {
        let group: String
        let d: String
    }

    static func outlines() -> Outlines {
        let figures = BodyFigure.allCases.flatMap { figure in
            BodySide.allCases.map { side in
                let outline = BodyOutline.of(figure, side)
                return Figure(
                    figure: figure.rawValue,
                    side: side == .front ? "front" : "back",
                    hairBehind: outline.hairBehind.map(svg),
                    body: outline.body.map(svg),
                    muscles: outline.muscles.map { Muscle(group: $0.group.rawValue, d: svg($0.path)) },
                    hair: svg(outline.hair)
                )
            }
        }
        return Outlines(width: BodyOutline.size.width, height: BodyOutline.size.height, figures: figures)
    }

    /// A path as SVG path data, to two decimals: finer than a pixel at any
    /// size the map is drawn.
    static func svg(_ path: CGPath) -> String {
        var parts: [String] = []
        func point(_ p: CGPoint) -> String { "\(number(p.x)) \(number(p.y))" }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint: parts.append("M\(point(e.points[0]))")
            case .addLineToPoint: parts.append("L\(point(e.points[0]))")
            case .addQuadCurveToPoint: parts.append("Q\(point(e.points[0])) \(point(e.points[1]))")
            case .addCurveToPoint: parts.append("C\(point(e.points[0])) \(point(e.points[1])) \(point(e.points[2]))")
            case .closeSubpath: parts.append("Z")
            @unknown default: break
            }
        }
        return parts.joined()
    }

    private static func number(_ value: CGFloat) -> String {
        let rounded = (Double(value) * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    // MARK: Expectations

    struct Expected: Encodable {
        /// The file the numbers are counted from, beside this one.
        let source = "coverage-backup.json"
        let now: Date
        let timeZone = "UTC"
        let firstWeekday = "monday"
        let workouts: [Workout]
        let activity: [Day]
        let heat: [Heat]
        let progress: [Progress]
    }

    struct Workout: Encodable {
        let id: UUID
        let name: String
        let day: String
        /// What the workout is worth in the activity graph — see
        /// `WorkoutSession.setCount`.
        let setCount: Int
    }

    struct Day: Encodable {
        let day: String
        let sets: Int
    }

    struct Heat: Encodable {
        /// The `HeatMapPeriod` case: "all", "year", "sixMonths",
        /// "threeMonths", "month".
        let period: String
        /// "all" for every category, "standard" for Strength alone, the
        /// heat map's own choice.
        let categories: String
        let start: Date?
        /// Every muscle group, also the untrained ones.
        let muscles: [MuscleCount]
    }

    struct MuscleCount: Encodable {
        let group: String
        let main: Int
        let secondary: Int
        /// Of the most trained one, 0 to 1: what the colour is made of.
        let share: Double
    }

    struct Progress: Encodable {
        /// `catalog:<key>` or `own:<folded name>` — see `ExerciseIdentity`.
        let identity: String
        let metrics: [String]
        let points: [Series]
        /// The personal records, in the order the history lists them.
        let records: [Record]
    }

    struct Record: Encodable {
        let date: Date
        let mode: String
        let side: String
        let weightKg: Double
        let reps: Int
    }

    struct Series: Encodable {
        let metric: String
        let points: [Point]
    }

    struct Point: Encodable {
        let date: Date
        let line: String
        let mode: String
        let value: Double
        let setCount: Int
    }

    static func expected(in context: ModelContext) throws -> Expected {
        let calendar = Self.calendar
        func day(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }

        let sessions = try context.fetch(FetchDescriptor(
            predicate: WorkoutSession.trained, sortBy: [SortDescriptor(\.date)]
        ))
        let workouts = sessions.map { Workout(id: $0.id, name: $0.name, day: day($0.date), setCount: $0.setCount) }
        var byDay: [String: Int] = [:]
        for workout in workouts { byDay[workout.day, default: 0] += workout.setCount }
        let activity = byDay.keys.sorted().map { Day(day: $0, sets: byDay[$0]!) }

        let entries = try context.fetch(FetchDescriptor<ExerciseEntry>())
        let definitions = try context.fetch(FetchDescriptor<ExerciseDefinition>())
        var heat: [Heat] = []
        for (name, categories) in [("all", nil), ("standard", CategoryFilter.standard)] as [(String, CategoryFilter?)] {
            let history = MuscleGroupHistory(entries: entries, definitions: definitions, categories: categories)
            for period in HeatMapPeriod.allCases {
                let map = MuscleHeat(history: history, period: period, now: now, calendar: calendar)
                heat.append(Heat(
                    period: String(describing: period),
                    categories: name,
                    start: map.start,
                    muscles: MuscleGroup.allCases.map { group in
                        let sets = map.sets(for: group)
                        return MuscleCount(group: group.rawValue, main: sets.main, secondary: sets.secondary, share: map.share(for: group))
                    }
                ))
            }
        }

        let history = ExerciseHistory.fetch(in: context)
        let progress = history.identitiesWithHistory.map { identity in
            let progress = ExerciseProgress(entries: history.entries(of: identity))
            return Progress(
                identity: text(identity),
                metrics: progress.metrics.map(\.rawValue),
                points: progress.metrics.map { metric in
                    Series(metric: metric.rawValue, points: progress.points(for: metric).map {
                        Point(date: $0.date, line: $0.line.rawValue, mode: $0.mode.rawValue, value: $0.value, setCount: $0.setCount)
                    })
                },
                records: progress.records.map {
                    Record(date: $0.date, mode: $0.mode.rawValue, side: $0.side.rawValue, weightKg: $0.set.weightKg, reps: $0.set.reps)
                }
            )
        }
        .sorted { $0.identity < $1.identity }

        return Expected(now: now, workouts: workouts, activity: activity, heat: heat, progress: progress)
    }

    private static func text(_ identity: ExerciseIdentity) -> String {
        switch identity {
        case .catalog(let key): "catalog:\(key)"
        case .own(let key): "own:\(key)"
        }
    }
}
