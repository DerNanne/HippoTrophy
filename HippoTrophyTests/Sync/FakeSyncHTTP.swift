import Foundation
@testable import HippoTrophy

/// `MemorySyncServer` behind the HTTP of `web/server`, for one user: the
/// paths, the headers and the words for a no, as its README has them. Each
/// answers on a host of its own, so tests side by side do not meet.
@MainActor
final class FakeSyncHTTP {
    struct Answer {
        var status: Int
        var headers: [String: String] = [:]
        var body = Data()

        static func json(_ status: Int, _ content: [String: Any], _ headers: [String: String] = [:]) -> Answer {
            Answer(status: status, headers: headers, body: try! JSONSerialization.data(withJSONObject: content))
        }
    }

    nonisolated let host = "\(UUID().uuidString.lowercased()).example.test"
    let server = MemorySyncServer()
    let user = "alex"
    var password = "change-me"
    /// Those signed in. A new password ends them all.
    private(set) var tokens: Set<String> = []
    /// What came, with its headers.
    private(set) var requests: [URLRequest] = []
    /// What comes instead of the server's answer.
    var instead: ((URLRequest) throws -> Answer?) = { _ in nil }
    /// A proxy that compresses on the way marks every tag as weak.
    var marksTagsAsWeak = false

    private nonisolated static let lock = NSLock()
    private nonisolated(unsafe) static var servers: [String: FakeSyncHTTP] = [:]

    init() {
        Self.lock.withLock { Self.servers[host] = self }
    }

    nonisolated static func server(for host: String?) -> FakeSyncHTTP? {
        guard let host else { return nil }
        return lock.withLock { servers[host] }
    }

    /// The address a user would type.
    nonisolated var address: String { "https://\(host)" }

    /// A session that reaches these servers and nothing else.
    nonisolated static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeSyncHTTPProtocol.self]
        return URLSession(configuration: configuration)
    }

    func client(token: String? = nil) throws -> ServerClient {
        ServerClient(address: try ServerAddress.parse(address).get(), token: token, session: Self.session)
    }

    func signedIn() async throws -> ServerClient {
        var client = try client()
        client.token = try await client.signIn(user: user, password: password).token
        return client
    }

    /// As `hippotrophy user password` does it.
    func change(password: String) {
        self.password = password
        tokens = []
    }

    func forgetRequests() {
        requests = []
    }

    var asked: [String] {
        requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
    }

    // MARK: -

    fileprivate func answer(_ request: URLRequest, body: Data) async throws -> Answer {
        requests.append(request)
        if let instead = try instead(request) { return instead }
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        func header(_ name: String) -> String? { request.value(forHTTPHeaderField: name) }

        if path == "/api/version" { return .json(200, ["name": "HippoTrophy", "api": 1, "version": "0.0.0"]) }
        if path == "/api/session", method == "POST" { return signIn(body, type: header("Content-Type")) }
        guard let token = header("Authorization").flatMap({ $0.wholeMatch(of: /Bearer (.+)/)?.1 }).map(String.init), tokens.contains(token) else {
            return .json(401, ["error": "not_signed_in"])
        }
        switch (method, path) {
        case ("DELETE", "/api/session"):
            tokens.remove(token)
            return Answer(status: 204)
        case ("GET", "/api/data"):
            let state = server.fetch(unless: header("If-None-Match").flatMap(Self.tag))
            switch state.content {
            case .empty: return Answer(status: 204, headers: current)
            case .unchanged: return Answer(status: 304, headers: current)
            case .document(let document, _): return Answer(status: 200, headers: current, body: try Gzip.pack(document))
            }
        case ("PUT", "/api/data"):
            return try write(body, header)
        case ("GET", "/api/photos"):
            return .json(200, ["photos": Array(server.storedPhotos.keys)])
        case ("GET", _) where path.hasPrefix("/api/photos/"):
            guard let data = server.storedPhotos[String(path.dropFirst("/api/photos/".count))] else { return .json(404, ["error": "not_found"]) }
            return Answer(status: 200, body: data)
        case ("PUT", _) where path.hasPrefix("/api/photos/"):
            let hash = String(path.dropFirst("/api/photos/".count))
            guard MemorySyncServer.hash(body) == hash else { return .json(422, ["error": "hash_mismatch"]) }
            let isNew = server.storedPhotos[hash] == nil
            server.putPhoto(body, hash: hash)
            return Answer(status: isNew ? 201 : 204)
        default:
            return .json(404, ["error": "not_found"])
        }
    }

    private var current: [String: String] {
        var headers = ["X-Dataset-Id": server.datasetId.description]
        headers["ETag"] = server.etag.map { (marksTagsAsWeak ? "W/" : "") + "\"\($0)\"" }
        return headers
    }

    private func signIn(_ body: Data, type: String?) -> Answer {
        guard type == "application/json" else { return .json(415, ["error": "json_only"]) }
        guard let content = try? JSONSerialization.jsonObject(with: body) as? [String: Any], content["bearer"] as? Bool == true else {
            return .json(400, ["error": "bad_request"])
        }
        guard (content["user"] as? String)?.lowercased() == user, content["password"] as? String == password else {
            return .json(401, ["error": "wrong_login"])
        }
        let token = "\(UUID().uuidString.lowercased()).key"
        tokens.insert(token)
        return .json(200, ["user": user, "kind": "bearer", "expires": "2027-12-16T00:00:00.000Z", "token": token])
    }

    private func write(_ body: Data, _ header: (String) -> String?) throws -> Answer {
        struct Envelope: Decodable { var photos: [String] }
        guard let format = header("X-Sync-Format").flatMap(Int.init), let datasetId = header("X-Dataset-Id").flatMap(SyncID.init) else {
            return .json(400, ["error": "bad_request"])
        }
        let etag = header("If-Match").flatMap(Self.tag)
        guard etag != nil || header("If-None-Match") == "*" else { return .json(428, ["error": "precondition_required"]) }
        guard let end = body.firstIndex(of: 0x0a), let envelope = try? JSONDecoder().decode(Envelope.self, from: body[..<end]) else {
            return .json(400, ["error": "bad_envelope"])
        }
        let isFirst = server.document == nil
        let document = try Gzip.unpack(body[body.index(after: end)...])
        let write = SyncWrite(datasetId: datasetId, syncFormat: format, etag: etag, photos: envelope.photos, document: document)
        switch server.write(write) {
        case .stored: return .json(isFirst ? 201 : 200, ["rev": server.revision], current)
        case .outdated: return .json(412, ["error": "precondition_failed"], current)
        case .datasetChanged: return .json(409, ["error": "dataset_changed"], current)
        case .formatTooOld(let format): return .json(409, ["error": "format_too_old", "syncFormat": format], current)
        case .photosMissing(let missing): return .json(422, ["error": "photos_missing", "missing": Array(missing)], current)
        }
    }

    private static func tag(_ header: String) -> String? {
        header.wholeMatch(of: /(?:W\/)?"(.+)"/).map { String($0.1) }
    }
}

final class FakeSyncHTTPProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        FakeSyncHTTP.server(for: request.url?.host) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let server = FakeSyncHTTP.server(for: url.host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let (request, body) = (request, FakeWebDAVProtocol.body(of: request))
        Task { @MainActor in
            do {
                let answer = try await server.answer(request, body: body)
                let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
                if (300..<304).contains(answer.status), let target = answer.headers["Location"].flatMap({ URL(string: $0, relativeTo: url) }) {
                    self.client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
                }
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                self.client?.urlProtocol(self, didLoad: answer.body)
                self.client?.urlProtocolDidFinishLoading(self)
            } catch {
                self.client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    override func stopLoading() {}
}
