import Foundation

/// What the sync asks of the server — see `web/server/README.md`. It keeps
/// one document for an account, gives it a new tag with every write, and
/// takes a write only from someone who knew the state before it.
@MainActor
protocol SyncServer {
    /// The document there is, unless it is still the one under `etag`.
    func fetch(unless etag: String?) async throws -> SyncServerState
    func write(_ write: SyncWrite) async throws -> SyncWriteAnswer
    /// The hashes of the photos there.
    func photos() async throws -> Set<String>
    func photo(_ hash: String) async throws -> Data
    func putPhoto(_ data: Data, hash: String) async throws
}

nonisolated struct SyncServerState: Equatable {
    enum Content: Equatable {
        /// Still the one asked about.
        case unchanged
        /// Nobody has written one yet.
        case empty
        case document(Data, etag: String)
    }

    var datasetId: SyncID
    var content: Content
}

nonisolated struct SyncWrite: Equatable {
    var datasetId: SyncID
    var syncFormat: Int
    /// The state this one is built on; nil for the first there is.
    var etag: String?
    /// The hashes of the photos the document names.
    var photos: [String]
    var document: Data
}

nonisolated enum SyncWriteAnswer: Equatable {
    case stored(etag: String)
    /// Somebody wrote since: fetch, merge, write again.
    case outdated
    case datasetChanged
    /// The server keeps a newer format than the one written.
    case formatTooOld(Int)
    case photosMissing(Set<String>)
}

nonisolated enum SyncServerError: Error, Equatable {
    /// Too much at once there: again in so many seconds.
    case busy(after: Double)
    /// The document names a photo the server does not have.
    case noSuchPhoto(String)
}
