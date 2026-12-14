import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// A store of one's own, read into a document, beside the backup of the same
/// store: for the web app's probe that its view of the one is the other
/// (`web/client/test/document.test.ts`). Never run by itself, and by hand
/// only on a copy — opening a store may migrate it:
///
///     TEST_RUNNER_PROBE_STORE=/path/to/copy/default.store \
///     TEST_RUNNER_PROBE_FOLDER=/path/to/folder xcodebuild test … \
///         '-only-testing:HippoTrophyTests/DocumentProbeTests'
///
/// Photos kept beside the store have to be copied with it, or it cannot be
/// read.
@MainActor
struct DocumentProbeTests {
    private static let store = ProcessInfo.processInfo.environment["PROBE_STORE"]
    private static let folder = ProcessInfo.processInfo.environment["PROBE_FOLDER"]

    @Test(.enabled(if: store != nil && folder != nil))
    func readAStoreOfOnesOwn() throws {
        let store = try #require(Self.store), folder = URL(filePath: try #require(Self.folder), directoryHint: .isDirectory)
        let context = ModelContext(try AppSchema.openStore(at: URL(filePath: store)))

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
