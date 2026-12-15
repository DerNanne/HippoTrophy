import Foundation

/// The files the sync keeps beside the store: the anchor, the server's
/// document while it is being written into the store, and photos fetched for
/// that and not in the store yet.
nonisolated struct SyncFiles {
    enum Problem: Error, Equatable {
        /// There is a file, and this app cannot make sense of it. Never taken
        /// for none: without an anchor the sync would begin anew.
        case unreadable(String)
    }

    let folder: URL

    private var anchorFile: URL { folder.appending(path: "anchor.json", directoryHint: .notDirectory) }
    private var incomingFile: URL { folder.appending(path: "incoming.json", directoryHint: .notDirectory) }
    private var photoFolder: URL { folder.appending(path: "photos", directoryHint: .isDirectory) }

    // MARK: Anchor and incoming

    func anchor() throws -> SyncAnchor? {
        try read(SyncAnchor.self, from: anchorFile)
    }

    func keep(_ anchor: SyncAnchor) throws {
        try write(anchor, to: anchorFile)
    }

    func incoming() throws -> SyncIncoming? {
        try read(SyncIncoming.self, from: incomingFile)
    }

    func keep(_ incoming: SyncIncoming) throws {
        try write(incoming, to: incomingFile)
    }

    func dropIncoming() throws {
        try remove(incomingFile)
    }

    // MARK: Photos

    /// Nil also where the file is not what its name says: then it has to
    /// come again.
    func photo(_ hash: String) -> Data? {
        guard let data = try? Data(contentsOf: photoFolder.appending(path: hash, directoryHint: .notDirectory)),
              DocumentReader.hash(of: data) == hash
        else { return nil }
        return data
    }

    func keepPhoto(_ data: Data, hash: String) throws {
        try FileManager.default.createDirectory(at: photoFolder, withIntermediateDirectories: true)
        try data.write(to: photoFolder.appending(path: hash, directoryHint: .notDirectory), options: .atomic)
    }

    func dropPhotos() throws {
        try remove(photoFolder)
    }

    // MARK: -

    /// Just the version: read first, so that a file of another one is never
    /// half-read.
    private struct Version: Decodable {
        var version: Int
    }

    private func read<Content: Decodable>(_ type: Content.Type, from file: URL) throws -> Content? {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        guard let version = try? SyncDocument.decoder.decode(Version.self, from: data).version, version == SyncAnchor.currentVersion,
              let content = try? SyncDocument.decoder.decode(type, from: data)
        else { throw Problem.unreadable(file.lastPathComponent) }
        return content
    }

    /// Whole or not at all: written beside the old one and moved over it.
    private func write(_ content: some Encodable, to file: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try SyncDocument.encoder.encode(content).write(to: file, options: .atomic)
    }

    private func remove(_ file: URL) throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }
}
