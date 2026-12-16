import Foundation

/// The files the sync keeps beside the store: the anchor, the one it is to
/// become while the store is being written, what is yet to be told about
/// that, and photos fetched for it and not in the store yet.
nonisolated struct SyncFiles {
    enum Problem: Error, Equatable {
        /// There is a file, and this app cannot make sense of it. Never taken
        /// for none: without an anchor the sync would begin anew.
        case unreadable(String)
    }

    let folder: URL

    private var anchorFile: URL { folder.appending(path: "anchor.json", directoryHint: .notDirectory) }
    private var nextFile: URL { folder.appending(path: "next.json", directoryHint: .notDirectory) }
    private var newsFile: URL { folder.appending(path: "news.json", directoryHint: .notDirectory) }
    private var photoFolder: URL { folder.appending(path: "photos", directoryHint: .isDirectory) }

    // MARK: The anchor and the next one

    func anchor() throws -> SyncAnchor? {
        try read(SyncAnchor.self, from: anchorFile)
    }

    func keep(_ anchor: SyncAnchor) throws {
        try write(anchor, to: anchorFile)
    }

    /// What the anchor is to be once the store is saved. Found at launch, a
    /// run was broken off in between.
    func next() throws -> SyncAnchor? {
        try read(SyncAnchor.self, from: nextFile)
    }

    func keepNext(_ anchor: SyncAnchor) throws {
        try write(anchor, to: nextFile)
    }

    /// Makes it the anchor, in one move: there is never both, nor neither.
    func takeNext() throws {
        guard rename(nextFile.path(percentEncoded: false), anchorFile.path(percentEncoded: false)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func dropNext() throws {
        try remove(nextFile)
    }

    /// Whether a run left something to finish: the next anchor, or news
    /// nobody told.
    var hasOpenEnds: Bool {
        [nextFile, newsFile].contains { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    // MARK: News

    func news() throws -> SyncNews? {
        try read(SyncNews.self, from: newsFile)
    }

    func keep(_ news: SyncNews) throws {
        try write(news, to: newsFile)
    }

    func dropNews() throws {
        try remove(newsFile)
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

    /// The server is not this device's any more: nothing of it is kept.
    func dropAll() throws {
        try remove(folder)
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
