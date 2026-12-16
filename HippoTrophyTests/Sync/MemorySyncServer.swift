import CryptoKit
import Foundation
@testable import HippoTrophy

/// The server of `web/server`, in memory and for one account: the same
/// checks in the same order, a new tag with every write.
@MainActor
final class MemorySyncServer: SyncServer {
    var datasetId = SyncID(UUID())
    private(set) var document: Data?
    private(set) var revision = 0
    private(set) var storedPhotos: [String: Data] = [:]

    var etag: String? {
        document.map { "\(revision)-\(Self.hash($0).prefix(8))" }
    }

    func content() throws -> SyncDocument? {
        try document.map(SyncDocument.read)
    }

    func fetch(unless etag: String?) -> SyncServerState {
        guard let document, let current = self.etag else { return SyncServerState(datasetId: datasetId, content: .empty) }
        return SyncServerState(datasetId: datasetId, content: etag == current ? .unchanged : .document(document, etag: current))
    }

    func write(_ write: SyncWrite) -> SyncWriteAnswer {
        guard write.datasetId == datasetId else { return .datasetChanged }
        if let format = document.flatMap(Self.format), write.syncFormat < format { return .formatTooOld(format) }
        guard write.etag == etag else { return .outdated }
        let missing = Set(write.photos).subtracting(storedPhotos.keys)
        guard missing.isEmpty else { return .photosMissing(missing) }
        document = write.document
        revision += 1
        return .stored(etag: etag!)
    }

    func photos() -> Set<String> {
        Set(storedPhotos.keys)
    }

    func photo(_ hash: String) throws -> Data {
        guard let data = storedPhotos[hash] else { throw SyncServerError.noSuchPhoto(hash) }
        return data
    }

    func putPhoto(_ data: Data, hash: String) {
        precondition(Self.hash(data) == hash, "the server refuses a photo under another hash")
        storedPhotos[hash] = data
    }

    // MARK: What is done to a server

    /// Another client's write, over whatever is there.
    func overwrite(with document: SyncDocument) throws {
        try overwrite(with: document.encoded())
    }

    func overwrite(with data: Data) {
        document = data
        revision += 1
    }

    /// A copy put back with `restore`: the document of then, under its
    /// number, as another set of data.
    func restore(_ document: Data, revision: Int, asNewSet: Bool = true) {
        self.document = document
        self.revision = revision
        if asNewSet { datasetId = SyncID(UUID()) }
    }

    func lose(photo hash: String) {
        storedPhotos[hash] = nil
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func format(of data: Data) -> Int? {
        struct Version: Decodable { var syncFormat: Int }
        return try? JSONDecoder().decode(Version.self, from: data).syncFormat
    }
}

/// The way from one device to the server: what is asked passes here, may get
/// lost on the way there or back, and takes time, in which the user goes on.
@MainActor
final class SyncLine: SyncServer {
    enum Request: Hashable {
        case fetch, write, photos, photo(String), putPhoto(String)
    }

    let server: any SyncServer
    private(set) var requests: [Request] = []
    /// Throwing here loses the request …
    var before: (Request) throws -> Void = { _ in }
    /// … and here the answer.
    var after: (Request) throws -> Void = { _ in }
    /// What comes for every photo asked for.
    var photoInstead: Data?

    init(to server: any SyncServer) {
        self.server = server
    }

    func forgetRequests() {
        requests = []
    }

    private func ask<Answer>(_ request: Request, _ answer: () async throws -> Answer) async throws -> Answer {
        requests.append(request)
        await Task.yield()
        try before(request)
        let answer = try await answer()
        try after(request)
        return answer
    }

    func fetch(unless etag: String?) async throws -> SyncServerState {
        try await ask(.fetch) { try await server.fetch(unless: etag) }
    }

    func write(_ write: SyncWrite) async throws -> SyncWriteAnswer {
        try await ask(.write) { try await server.write(write) }
    }

    func photos() async throws -> Set<String> {
        try await ask(.photos) { try await server.photos() }
    }

    func photo(_ hash: String) async throws -> Data {
        try await ask(.photo(hash)) {
            let data = try await server.photo(hash)
            return photoInstead ?? data
        }
    }

    func putPhoto(_ data: Data, hash: String) async throws {
        try await ask(.putPhoto(hash)) { try await server.putPhoto(data, hash: hash) }
    }
}
