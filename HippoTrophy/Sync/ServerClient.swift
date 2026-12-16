import Foundation

/// The server of `web/server` over HTTPS: what its README says it answers,
/// and nothing about what the document says.
struct ServerClient {
    let address: ServerAddress
    /// What the server gave for the password; nil before that.
    var token: String?
    var session: URLSession = .forServer

    /// What the server says it is. Asked before a password is sent anywhere.
    func check() async throws {
        struct Version: Decodable { var name: String; var api: Int }
        let answer = try await send(request("GET", "version"))
        guard answer.status == 200, let version = answer.json(Version.self), version.name == "HippoTrophy" else {
            throw answer.status >= 500 ? answer.refusal : ServerProblem.notAServer
        }
        guard version.api <= Self.api else { throw ServerProblem.appTooOld }
    }

    /// The version of the server's language this app speaks.
    private static let api = 1

    struct Login: Decodable, Equatable {
        /// As the server spells the name.
        var user: String
        var token: String
    }

    /// The password is sent once, for a token that stands for this device.
    func signIn(user: String, password: String) async throws -> Login {
        struct Credentials: Encodable { var user: String; var password: String; var bearer = true }
        var request = request("POST", "session")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Credentials(user: user, password: password))
        let answer = try await send(request)
        switch answer.status {
        case 200:
            guard let login = answer.json(Login.self) else { throw ServerProblem.notAServer }
            return login
        // 400: longer than any name or password there is.
        case 400, 401: throw ServerProblem.wrongLogin
        case 429: throw ServerProblem.tooManyAttempts(answer.retryAfter ?? 60)
        default: throw answer.refusal
        }
    }

    /// Ends the token. One the server does not know is ended already.
    func signOut() async throws {
        let answer = try await send(request("DELETE", "session"))
        guard answer.status == 204 || answer.status == 401 else { throw answer.refusal }
    }
}

// MARK: - The document and its photos

extension ServerClient: SyncServer {
    func fetch(unless etag: String?) async throws -> SyncServerState {
        var request = request("GET", "data")
        if let etag { request.setValue("\"\(etag)\"", forHTTPHeaderField: "If-None-Match") }
        let answer = try await send(request)
        guard [200, 204, 304].contains(answer.status) else { throw answer.refusal }
        guard let datasetId = answer.header("X-Dataset-Id").flatMap(SyncID.init) else { throw ServerProblem.notAServer }
        switch answer.status {
        case 204: return SyncServerState(datasetId: datasetId, content: .empty)
        case 304: return SyncServerState(datasetId: datasetId, content: .unchanged)
        default:
            guard let current = answer.etag else { throw ServerProblem.notAServer }
            let packed = answer.data
            let document = try await Task.detached(priority: .userInitiated) { try Gzip.unpack(packed) }.value
            return SyncServerState(datasetId: datasetId, content: .document(document, etag: current))
        }
    }

    /// The first line is for the server, which reads no further: the photos
    /// the document names.
    func write(_ write: SyncWrite) async throws -> SyncWriteAnswer {
        nonisolated struct Envelope: Encodable { var photos: [String] }
        var request = request("PUT", "data")
        request.setValue(write.datasetId.description, forHTTPHeaderField: "X-Dataset-Id")
        request.setValue(String(write.syncFormat), forHTTPHeaderField: "X-Sync-Format")
        if let etag = write.etag {
            request.setValue("\"\(etag)\"", forHTTPHeaderField: "If-Match")
        } else {
            request.setValue("*", forHTTPHeaderField: "If-None-Match")
        }
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = try await Task.detached(priority: .userInitiated) {
            try JSONEncoder().encode(Envelope(photos: write.photos)) + Data([0x0a]) + Gzip.pack(write.document)
        }.value

        let answer = try await send(request)
        switch (answer.status, answer.reason) {
        case (200, _), (201, _):
            guard let etag = answer.etag else { throw ServerProblem.notAServer }
            return .stored(etag: etag)
        case (412, _):
            return .outdated
        case (409, "dataset_changed"):
            return .datasetChanged
        case (409, "format_too_old"):
            struct Format: Decodable { var syncFormat: Int }
            return .formatTooOld(answer.json(Format.self)?.syncFormat ?? write.syncFormat + 1)
        case (422, "photos_missing"):
            struct Missing: Decodable { var missing: Set<String> }
            guard let missing = answer.json(Missing.self)?.missing else { throw answer.refusal }
            return .photosMissing(missing)
        default:
            throw answer.refusal
        }
    }

    func photos() async throws -> Set<String> {
        struct Photos: Decodable { var photos: Set<String> }
        let answer = try await send(request("GET", "photos"))
        guard answer.status == 200 else { throw answer.refusal }
        guard let photos = answer.json(Photos.self)?.photos else { throw ServerProblem.notAServer }
        return photos
    }

    func photo(_ hash: String) async throws -> Data {
        let answer = try await send(request("GET", "photos/" + hash))
        if answer.status == 404 { throw SyncServerError.noSuchPhoto(hash) }
        guard answer.status == 200 else { throw answer.refusal }
        return answer.data
    }

    func putPhoto(_ data: Data, hash: String) async throws {
        var request = request("PUT", "photos/" + hash)
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let answer = try await send(request)
        guard answer.status == 201 || answer.status == 204 else { throw answer.refusal }
    }
}

// MARK: - One request

private extension ServerClient {
    struct Answer {
        let data: Data
        let response: HTTPURLResponse

        var status: Int { response.statusCode }

        func header(_ name: String) -> String? {
            response.value(forHTTPHeaderField: name)
        }

        /// The tag without its quotes. A proxy that compresses marks it as
        /// weak; it names the same state.
        var etag: String? {
            guard var tag = header("ETag") else { return nil }
            if tag.hasPrefix("W/") { tag.removeFirst(2) }
            guard tag.count > 2, tag.hasPrefix("\""), tag.hasSuffix("\"") else { return nil }
            return String(tag.dropFirst().dropLast())
        }

        var retryAfter: Double? {
            header("Retry-After").flatMap(Double.init)
        }

        func json<Content: Decodable>(_ type: Content.Type) -> Content? {
            try? JSONDecoder().decode(type, from: data)
        }

        /// The server's word for a no.
        var reason: String? {
            struct Refusal: Decodable { var error: String }
            return json(Refusal.self)?.error
        }

        /// What a no means where the request had no answer of its own for it.
        var refusal: Error {
            switch status {
            case 401: return ServerProblem.signedOut
            case 413: return ServerProblem.tooLarge
            // With a time it means it: too much at once. Without one it is a
            // proxy's, and nobody behind it.
            case 503 where retryAfter != nil: return SyncServerError.busy(after: retryAfter ?? 0)
            case 200..<400, 404, 405: return ServerProblem.notAServer
            default: return ServerProblem.refused(status: status, reason: reason)
            }
        }
    }

    func request(_ method: String, _ path: String) -> URLRequest {
        var request = URLRequest(url: address.api(path))
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        // Without anything moving, not in all.
        request.timeoutInterval = 30
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    func send(_ request: URLRequest) async throws -> Answer {
        let (data, response) = try await session.data(for: request, delegate: StaysHere())
        guard let response = response as? HTTPURLResponse else { throw ServerProblem.notAServer }
        return Answer(data: data, response: response)
    }
}

/// The server sends nobody elsewhere. Whoever does is not it, and gets
/// neither the password nor the token nor the document.
private nonisolated final class StaysHere: NSObject, URLSessionTaskDelegate {
    // Not the async one: the compiler of Xcode 27.3 crashes on it.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

extension URLSession {
    /// Keeps nothing: no cookies, no copies of what was fetched.
    nonisolated static let forServer: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()
}
