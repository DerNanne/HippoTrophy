import Foundation
import Testing
@testable import HippoTrophy

private let liveServer = ProcessInfo.processInfo.environment["SYNC_SERVER"]

/// The same against the real server of `web/server`, which has to be running:
/// skipped where nobody says where. Each test takes a user of its own, who
/// has nothing on the server yet.
///
///     cd web/server
///     export HIPPOTROPHY_DATA=$(mktemp -d)
///     for user in live-1 live-2 live-3; do echo change-me | node src/cli.ts user add $user; done
///     HIPPOTROPHY_LISTEN_PORT=8090 node src/main.ts
///
///     TEST_RUNNER_SYNC_SERVER=http://localhost:8090 xcodebuild test … -only-testing:HippoTrophyTests/ServerLiveTests
@MainActor
@Suite(.enabled(if: liveServer != nil))
struct ServerLiveTests {
    typealias Device = SyncTestDevice

    private static let password = "change-me"

    private func client() throws -> ServerClient {
        ServerClient(address: try ServerAddress.parse(try #require(liveServer), allowsLoopback: true).get())
    }

    private func signedIn(_ user: String) async throws -> ServerClient {
        var client = try client()
        client.token = try await client.signIn(user: user, password: Self.password).token
        return client
    }

    private func write(in datasetId: SyncID, over etag: String? = nil, format: Int = 3, photos: [String] = []) -> SyncWrite {
        SyncWrite(datasetId: datasetId, syncFormat: format, etag: etag, photos: photos, document: Data(#"{"syncFormat":\#(format)}"#.utf8))
    }

    @Test func theClientAndTheServerSpeakTheSame() async throws {
        try await client().check()
        await #expect(throws: ServerProblem.wrongLogin) { try await client().signIn(user: "live-1", password: "wrong") }
        await #expect(throws: ServerProblem.signedOut) { try await client().fetch(unless: nil) }

        let client = try await signedIn("live-1")
        let state = try await client.fetch(unless: nil)
        try #require(state.content == .empty, "a user somebody wrote for already")
        let datasetId = state.datasetId

        let first = try await client.write(write(in: datasetId))
        let etag = try #require(first.etag)
        #expect(etag.hasPrefix("1-"))
        #expect(try await client.fetch(unless: etag).content == .unchanged)
        #expect(try await client.fetch(unless: nil).content == .document(write(in: datasetId).document, etag: etag))
        #expect(try await client.write(write(in: datasetId)) == .outdated)
        #expect(try await client.write(write(in: SyncID(UUID()), over: etag)) == .datasetChanged)

        let (photo, hash) = (Device.photo(1), Device.hash(ofPhoto: 1))
        #expect(try await client.write(write(in: datasetId, over: etag, photos: [hash])) == .photosMissing([hash]))
        await #expect(throws: SyncServerError.noSuchPhoto(hash)) { try await client.photo(hash) }
        try await client.putPhoto(photo, hash: hash)
        try await client.putPhoto(photo, hash: hash)
        #expect(try await client.photos() == [hash])
        #expect(try await client.photo(hash) == photo)
        await #expect(throws: ServerProblem.refused(status: 422, reason: "hash_mismatch")) {
            try await client.putPhoto(photo, hash: String(repeating: "0", count: 64))
        }

        let second = try #require(try await client.write(write(in: datasetId, over: etag, format: 5, photos: [hash])).etag)
        #expect(try await client.write(write(in: datasetId, over: second, format: 4)) == .formatTooOld(5))

        try await client.signOut()
        await #expect(throws: ServerProblem.signedOut) { try await client.fetch(unless: nil) }
        try await client.signOut()
    }

    /// Two people, two devices, answers that get lost: as in
    /// `SyncRunRandomTests`, over the line.
    @Test(arguments: [2, 3]) func twoDevicesEndUpTheSame(number: Int) async throws {
        let clock = SyncTestClock()
        let client = try await signedIn("live-\(number)")
        try #require(try await client.fetch(unless: nil).content == .empty, "a user somebody wrote for already")
        let devices = [try Device(on: client, clock: clock), try Device(on: client, clock: clock)]
        let users = devices.indices.map { SyncTestUser(devices[$0], seed: number * 10 + $0, share: nil) }
        var random = SyncTestRandom(seed: number)

        func run(_ index: Int) async throws {
            while case .needsConfirmation(let deletions) = try await devices[index].run.run() { try devices[index].run.confirm(deletions) }
        }
        for index in [0, 1] { try await run(index) }
        for _ in 0..<80 {
            let index = Int.random(in: 0...1, using: &random)
            if random.chance(60) {
                try users[index].doSomething()
                clock.advance()
            } else if random.chance(30) {
                devices[index].line.after = { if $0 == .write { throw URLError(.networkConnectionLost) } }
                defer { devices[index].line.after = { _ in } }
                do { try await run(index) } catch is URLError {}
            } else {
                try await run(index)
            }
        }
        for index in [0, 1, 0, 1] { try await run(index) }
        try Device.expectSame(devices[0], devices[1])
        guard case .document(let data, _) = try await client.fetch(unless: nil).content else {
            Issue.record("nothing on the server")
            return
        }
        let found = try SyncDocument.read(from: data).records(differingFrom: devices[0].read())
        #expect(found.isEmpty, "\(found.map(\.description).sorted())")
    }
}
