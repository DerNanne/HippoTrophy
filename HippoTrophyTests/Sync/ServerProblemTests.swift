import Foundation
import Testing
@testable import HippoTrophy

/// What went wrong, and what the user is told to expect of it.
struct ServerProblemTests {
    @Test func whatTheServerSaysHasAWordOfItsOwn() {
        #expect(ServerProblem.from(SyncServerError.busy(after: 5)) == .busy)
        #expect(ServerProblem.from(SyncServerError.noSuchPhoto("a1")) == .photoGone)
        #expect(ServerProblem.from(SyncRun.Problem.photosMissing(["a1"])) == .photoGone)
        #expect(ServerProblem.from(URLError(.timedOut)) == .connection(.unreachable))
        #expect(ServerProblem.from(ServerProblem.tooLarge) == .tooLarge)
    }

    /// Nothing is tried again by itself before there is a connection.
    @Test func whileSigningInNothingIsPromised() {
        let problems: [ServerProblem] = [
            .connection(.unreachable), .busy, .keychain, .refused(status: 500, reason: nil), .refused(status: 503, reason: "storage_full"),
            .wrongLogin, .notAServer, .tooManyAttempts(90),
        ]
        for problem in problems {
            #expect(!problem.whileSigningIn.contains("tries again"), "\(problem)")
        }
        #expect(ServerProblem.refused(status: 503, reason: "storage_full").whileSigningIn == "The server answered with error 503 (storage_full).")
        #expect(ServerProblem.connection(.unreachable).localizedDescription.contains("tries again"))
    }

    /// Whoever disconnects is asked whose data stand, and one side gives way.
    @Test func disconnectingIsNotCalledHarmless() {
        #expect(!ServerProblem.forgotten.localizedDescription.contains("Nothing is lost"))
    }
}
