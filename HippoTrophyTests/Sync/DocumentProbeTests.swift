import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// Data of one's own, read into a document, beside the backup of the same
/// store: for the web app's probe that its view of the one is the other
/// (`web/client/test/document.test.ts`). Never run by itself. By hand, with
/// a store — a copy, opening one may migrate it, and with the photos kept
/// beside it, or it cannot be read — or with a backup, which is brought into
/// an empty store as the app brings one in:
///
///     TEST_RUNNER_PROBE_STORE=/path/to/copy/default.store \
///     TEST_RUNNER_PROBE_FOLDER=/path/to/folder xcodebuild test … \
///         '-only-testing:HippoTrophyTests/DocumentProbeTests'
///
///     TEST_RUNNER_PROBE_BACKUP=/path/to/backup.json TEST_RUNNER_PROBE_FOLDER=…
///
/// With a store, its document is also written into a new store, and with a
/// backup beside it into a store that holds the backup — the same data under
/// other ids, as another installation has it. `apply.txt` says how long that
/// took.
@MainActor
struct DocumentProbeTests {
    private static let store = ProcessInfo.processInfo.environment["PROBE_STORE"]
    private static let backup = ProcessInfo.processInfo.environment["PROBE_BACKUP"]
    private static let folder = ProcessInfo.processInfo.environment["PROBE_FOLDER"]

    @Test(.enabled(if: store != nil && folder != nil))
    func readAStoreOfOnesOwn() throws {
        let context = ModelContext(try AppSchema.openStore(at: URL(filePath: try #require(Self.store))))
        try write(context)
    }

    @Test(.enabled(if: backup != nil && folder != nil))
    func readABackupOfOnesOwn() throws {
        let context = ModelContext(try ModelContainer(
            for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        ))
        let data = try Data(contentsOf: URL(filePath: try #require(Self.backup)))
        let plan = ImportPlanner.plan(file: try BackupCoding.readBackup(from: data), existing: [], knownWorkoutIDs: [])
        _ = try BackupImporter(context: context).apply(plan, decisions: ImportDecisions(), selection: ImportSelection())
        try CatalogSync.run(in: context)
        try context.save()
        try write(context)
    }

    @Test(.enabled(if: store != nil && folder != nil))
    func writeAStoreOfOnesOwnIntoAnother() throws {
        let source = ModelContext(try AppSchema.openStore(at: URL(filePath: try #require(Self.store))))
        let document = try DocumentReader.read(source, build: 1)
        var photos: [String: Data] = [:]
        for data in try source.fetch(FetchDescriptor<ExercisePhoto>()).map(\.data) + source.fetch(FetchDescriptor<MachinePhoto>()).map(\.data) {
            photos[DocumentReader.photo(data, framing: .centered).hash] = data
        }
        var lines: [String] = []

        func apply(onto context: ModelContext, called name: String) throws {
            try CatalogSync.run(in: context)
            try context.save()
            let before = try DocumentReader.read(context, build: 1)
            let needed = try DocumentApplier.photosNeeded(for: document, from: before, in: context)
            #expect(needed.isSubset(of: Set(photos.keys)))
            let start = Date.now
            let report = try DocumentApplier.apply(document, from: before, in: context) { photos[$0] }
            let applied = Date.now
            try context.save()
            let saved = Date.now
            #expect(report.awaitedPhotos.isEmpty)
            // All but the catalog, which is the app's own.
            var expected = document
            let after = try DocumentReader.read(context, build: 1)
            expected.catalog = after.catalog
            for key in report.unknownCatalogKeys {
                expected.catalogSettings[key] = nil
            }
            #expect(after == expected)
            // Told again, there is nothing left to do.
            _ = try DocumentApplier.apply(document, from: after, in: context) { photos[$0] }
            #expect(!context.hasChanges)
            _ = try DocumentApplier.apply(expected, from: SyncDocument(), in: context) { photos[$0] }
            #expect(!context.hasChanges)
            lines.append(
                "\(name): \(document.workouts.count) workouts, \(document.templates.count) templates, "
                    + "\(needed.count) photos needed, \(report.unknownCatalogKeys.count) settings without an exercise, "
                    + String(format: "applied in %.2f s, saved in %.2f s, same afterwards: %@",
                             applied.timeIntervalSince(start), saved.timeIntervalSince(applied), after == expected ? "yes" : "NO")
            )
        }

        func memory() throws -> ModelContext {
            ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        }
        try apply(onto: try memory(), called: "a new store")
        if let backup = Self.backup {
            let context = try memory()
            let data = try Data(contentsOf: URL(filePath: backup))
            let plan = ImportPlanner.plan(file: try BackupCoding.readBackup(from: data), existing: [], knownWorkoutIDs: [])
            _ = try BackupImporter(context: context).apply(plan, decisions: ImportDecisions(), selection: ImportSelection())
            try apply(onto: context, called: "a store holding the backup")
        }

        let folder = URL(filePath: try #require(Self.folder), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(lines.joined(separator: "\n").utf8).write(to: folder.appending(path: "apply.txt"))
    }

    private func write(_ context: ModelContext) throws {
        let folder = URL(filePath: try #require(Self.folder), directoryHint: .isDirectory)
        let document = try DocumentReader.read(context, build: 1)
        // What a second reading and the file say is the first reading: only
        // then does a run without a change see none.
        #expect(try DocumentReader.read(context, build: 1) == document)
        #expect(try SyncDocument.read(from: document.encoded()) == document)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try document.encoded().write(to: folder.appending(path: "document.json"))
        let backup = try BackupExporter.everything(in: context, at: .now).file
        try BackupCoding.encoder.encode(backup).write(to: folder.appending(path: "backup.json"))
    }
}
