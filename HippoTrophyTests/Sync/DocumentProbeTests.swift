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
        _ = BackupImporter(context: context).apply(plan, decisions: ImportDecisions(), selection: ImportSelection())
        try CatalogSync.run(in: context)
        try context.save()
        try write(context)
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
