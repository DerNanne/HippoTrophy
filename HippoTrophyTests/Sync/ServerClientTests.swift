import Foundation
import Testing
@testable import HippoTrophy

/// What goes over the line to the server, and what its answers mean. The
/// server here is a stand-in; `ServerLiveTests` asks the real one.
@MainActor
struct ServerClientTests {
    private let http = FakeSyncHTTP()

    private func write(_ text: String = "{}", over etag: String? = nil, format: Int = 3, photos: [String] = []) -> SyncWrite {
        SyncWrite(datasetId: http.server.datasetId, syncFormat: format, etag: etag, photos: photos, document: Data(text.utf8))
    }

    // MARK: Who is there

    @Test func aHippoTrophyServerSaysSo() async throws {
        try await http.client().check()
        #expect(http.asked == ["GET /api/version"])
    }

    @Test func anythingElseIsNoServer() async throws {
        let answers: [FakeSyncHTTP.Answer] = [
            .init(status: 200, body: Data("<html>Welcome</html>".utf8)), .init(status: 404), .init(status: 401),
            .json(200, ["name": "Something", "api": 1]), .init(status: 302, headers: ["Location": "https://elsewhere.example.test/"]),
        ]
        for answer in answers {
            http.instead = { _ in answer }
            await #expect(throws: ServerProblem.notAServer) { try await http.client().check() }
        }
    }

    @Test func aServerAheadOfTheAppAsksForAnUpdate() async throws {
        http.instead = { _ in .json(200, ["name": "HippoTrophy", "api": 2]) }
        await #expect(throws: ServerProblem.appTooOld) { try await http.client().check() }
    }

    // MARK: Signing in

    @Test func thePasswordIsSentOnceForATokenWhichIsSentFromThenOn() async throws {
        let client = try await http.signedIn()
        #expect(http.tokens == [try #require(client.token)])
        _ = try await client.photos()
        #expect(http.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer \(client.token!)")

        try await client.signOut()
        #expect(http.tokens.isEmpty)
        try await client.signOut()
        await #expect(throws: ServerProblem.signedOut) { try await client.fetch(unless: nil) }
    }

    @Test func aWrongPasswordIsSaidToBe() async throws {
        await #expect(throws: ServerProblem.wrongLogin) { try await http.client().signIn(user: "alex", password: "wrong") }
        http.instead = { _ in .json(429, ["error": "too_many_attempts"], ["Retry-After": "840"]) }
        await #expect(throws: ServerProblem.tooManyAttempts(840)) { try await http.client().signIn(user: "alex", password: "wrong") }
        #expect(ServerProblem.tooManyAttempts(840).localizedDescription.contains("14 minutes"))
        http.instead = { _ in .json(503, ["error": "busy"], ["Retry-After": "2"]) }
        await #expect(throws: SyncServerError.busy(after: 2)) { try await http.client().signIn(user: "alex", password: "wrong") }
    }

    /// A server that sends elsewhere gets nothing sent after it there.
    @Test func nothingIsSentWhereARedirectLeads() async throws {
        let elsewhere = FakeSyncHTTP()
        let client = try await http.signedIn()
        http.instead = { request in
            .init(status: 307, headers: ["Location": elsewhere.address + (request.url?.path ?? "")])
        }
        await #expect(throws: ServerProblem.notAServer) { try await client.fetch(unless: nil) }
        await #expect(throws: ServerProblem.notAServer) { try await client.write(write()) }
        await #expect(throws: ServerProblem.notAServer) { try await http.client().signIn(user: "alex", password: "change-me") }
        #expect(elsewhere.requests.isEmpty)
    }

    // MARK: The document

    @Test func aDocumentGoesUpAndComesBackAsItWas() async throws {
        let client = try await http.signedIn()
        let datasetId = http.server.datasetId
        #expect(try await client.fetch(unless: nil) == SyncServerState(datasetId: datasetId, content: .empty))

        let text = #"{"syncFormat":3,"note":"Größe"}"#
        let etag = try #require(try await client.write(write(text)).etag)
        #expect(etag == http.server.etag, "without the quotes it has on the line")
        #expect(try await client.fetch(unless: nil) == SyncServerState(datasetId: datasetId, content: .document(Data(text.utf8), etag: etag)))
        #expect(try await client.fetch(unless: etag) == SyncServerState(datasetId: datasetId, content: .unchanged))

        #expect(try await client.write(write(over: etag)).etag?.hasPrefix("2-") == true)
        #expect(try await client.write(write(over: etag)) == .outdated)
        #expect(try await client.write(write()) == .outdated, "the first there is, and there is one")
    }

    @Test func aTagMarkedOnTheWayIsTheSameTag() async throws {
        http.marksTagsAsWeak = true
        let client = try await http.signedIn()
        let etag = try #require(try await client.write(write()).etag)
        #expect(etag == http.server.etag)
        #expect(try await client.fetch(unless: etag).content == .unchanged)
    }

    @Test func everyNoOfAWriteIsToldApart() async throws {
        let client = try await http.signedIn()
        var other = write()
        other.datasetId = SyncID(UUID())
        #expect(try await client.write(other) == .datasetChanged)
        let hash = String(repeating: "ab", count: 32)
        #expect(try await client.write(write(photos: [hash])) == .photosMissing([hash]))
        _ = try await client.write(write(#"{"syncFormat":5}"#, format: 5))
        #expect(try await client.write(write(over: http.server.etag, format: 4)) == .formatTooOld(5))

        let noes: [(FakeSyncHTTP.Answer, any Error & Equatable)] = [
            (.json(413, ["error": "data_too_large"]), ServerProblem.tooLarge),
            (.json(500, ["error": "internal"]), ServerProblem.refused(status: 500, reason: "internal")),
            (.init(status: 502), ServerProblem.refused(status: 502, reason: nil)),
            (.init(status: 503), ServerProblem.refused(status: 503, reason: nil)),
            (.json(503, ["error": "busy"], ["Retry-After": "2"]), SyncServerError.busy(after: 2)),
            (.init(status: 200), ServerProblem.notAServer),
        ]
        for (answer, problem) in noes {
            http.instead = { _ in answer }
            let error = await #expect(throws: (any Error).self) { try await client.write(write()) }
            #expect(error.map { "\($0)" } == "\(problem)")
        }
    }

    @Test func whatIsNoDocumentIsNotTakenForOne() async throws {
        let client = try await http.signedIn()
        let id = http.server.datasetId.description
        http.instead = { _ in .init(status: 200, headers: ["X-Dataset-Id": id, "ETag": "\"1-00000000\""], body: Data("<html>".utf8)) }
        await #expect(throws: Gzip.Problem.damaged) { try await client.fetch(unless: nil) }
        // A proxy's own page, with nothing of the server's on it.
        http.instead = { _ in .init(status: 200, body: Data("<html>".utf8)) }
        await #expect(throws: ServerProblem.notAServer) { try await client.fetch(unless: nil) }
        // 204 says there is nothing: only the server may.
        http.instead = { _ in .init(status: 204) }
        await #expect(throws: ServerProblem.notAServer) { try await client.fetch(unless: nil) }
    }

    // MARK: Photos

    @Test func photosGoUpAndComeBack() async throws {
        let client = try await http.signedIn()
        let (photo, hash) = (SyncTestDevice.photo(1), SyncTestDevice.hash(ofPhoto: 1))
        #expect(try await client.photos().isEmpty)
        try await client.putPhoto(photo, hash: hash)
        try await client.putPhoto(photo, hash: hash)
        #expect(try await client.photos() == [hash])
        #expect(try await client.photo(hash) == photo)
        let none = String(repeating: "0", count: 64)
        await #expect(throws: SyncServerError.noSuchPhoto(none)) { try await client.photo(none) }
        await #expect(throws: ServerProblem.refused(status: 422, reason: "hash_mismatch")) { try await client.putPhoto(photo, hash: none) }
    }

    // MARK: A whole run over it

    @Test func twoDevicesMeetOverHTTP() async throws {
        let clock = SyncTestClock()
        let client = try await http.signedIn()
        let (one, other) = (try SyncTestDevice(on: client, clock: clock), try SyncTestDevice(on: client, clock: clock))
        try one.addWorkout("Morning")
        one.addMachine("Leg Press", photo: 1)
        #expect(try await one.run.run() == .synced)
        #expect(try await other.run.run() == .synced)
        clock.advance()
        try other.workouts[0].notes = "From the other"
        #expect(try await other.run.run() == .synced)
        #expect(try await one.run.run() == .synced)
        #expect(try one.workouts[0].notes == "From the other")
        try SyncTestDevice.expectSame(one, other)
        #expect(http.server.revision == 2)
    }
}

extension SyncWriteAnswer {
    var etag: String? {
        if case .stored(let etag) = self { etag } else { nil }
    }
}
