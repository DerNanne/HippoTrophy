import Foundation

/// What went wrong with the server, in the words the settings show.
nonisolated enum ServerProblem: Error, Equatable {
    case address(ServerAddress.Problem)
    /// Not reached, or not trusted.
    case connection(SyncProblem)
    /// Somebody answered, and it is no HippoTrophy server.
    case notAServer
    /// It speaks a newer language than this app.
    case appTooOld
    case wrongLogin
    /// Too many wrong passwords: again in so many seconds.
    case tooManyAttempts(Double)
    /// It does not know this device any more: the password was changed, or
    /// the iPhone was set up from another one's backup.
    case signedOut
    /// More than the server takes.
    case tooLarge
    /// What came from the server is not what it should be.
    case unreadable
    /// It has too much to do, or other devices keep writing.
    case busy
    /// What this iPhone remembers of the server is damaged, or an older
    /// version of the app left it.
    case forgotten
    /// The keychain gives nothing out, or takes nothing.
    case keychain
    /// A photo is on none of the two.
    case photoGone
    /// Nothing is taken back while a workout runs, or under a page that
    /// writes back what it was opened with.
    case workoutRuns, pageIsOpen
    case refused(status: Int, reason: String?)
    case other(String)

    static func from(_ error: Error) -> ServerProblem {
        switch error {
        case let problem as ServerProblem: problem
        case let problem as ServerAddress.Problem: .address(problem)
        case let error as URLError: .connection(SyncProblem.from(error))
        case is Gzip.Problem, SyncDocument.ReadError.unreadable, SyncRun.Problem.wrongPhoto: .unreadable
        case SyncDocument.ReadError.tooNew: .appTooOld
        case is SyncFiles.Problem: .forgotten
        case is KeychainEntry.Failure: .keychain
        case SyncRun.Problem.photosMissing, SyncServerError.noSuchPhoto: .photoGone
        case SyncServerError.busy: .busy
        default: .other(error.localizedDescription)
        }
    }
}

extension ServerProblem: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .address(.empty):
            "Enter the address of your server."
        case .address(.notHTTPS):
            "The address has to start with https://. Over plain http, your password would cross the network unprotected."
        case .address(.invalid):
            "This is not an address the app can use. It looks like https://hippotrophy.example.com."
        case .connection(let problem):
            problem.localizedDescription
        case .notAServer:
            "There is no HippoTrophy server at this address. It is the address HippoTrophy Web opens under, with nothing after it."
        case .appTooOld:
            "The server is ahead of this version of the app. Update HippoTrophy to go on syncing. What you do until then stays on this iPhone and is sent after."
        case .wrongLogin:
            "The server did not accept the user name or password."
        case .tooManyAttempts(let seconds):
            "Too many wrong passwords. The server takes the next one in \(Self.wait(seconds))."
        case .signedOut:
            "The server does not know this iPhone any more. Sign in again to go on syncing. Nothing is lost."
        case .tooLarge:
            "The server does not take this much data. Whoever runs it can raise the limit."
        case .unreadable:
            "What the server sent could not be read. Nothing on this iPhone was changed."
        case .busy:
            "The server has a lot to do right now. The app tries again the next time it opens."
        case .forgotten:
            "What this iPhone remembers of the server could not be read. Disconnect and connect again. You are then asked whose data stand, so export a backup first."
        case .keychain:
            "The keychain of this iPhone did not answer. The app tries again the next time it opens."
        case .photoGone:
            "A photo is neither on this iPhone nor on the server any more. Choose it again for its exercise or machine to go on syncing."
        case .workoutRuns:
            "Finish your workout first."
        case .pageIsOpen:
            "The page you have open saves when you leave it. Go back from it first."
        case .refused(let status, let reason):
            "The server answered with error \(status)\(Self.inBrackets(reason)). The app tries again the next time it opens."
        case .other(let text):
            text
        }
    }

    /// The same where the user is signing in: nothing is tried again by
    /// itself then.
    var whileSigningIn: String {
        switch self {
        case .connection(.unreachable):
            "The server could not be reached. Check the address, and whether this iPhone is in a network that leads there."
        case .busy:
            "The server has a lot to do right now. Try again in a moment."
        case .keychain:
            "The keychain of this iPhone did not answer. Try again in a moment."
        case .refused(let status, let reason):
            "The server answered with error \(status)\(Self.inBrackets(reason))."
        default:
            localizedDescription
        }
    }

    /// The same where the user takes back what came. The server is asked only
    /// for a photo.
    var whileUndoing: String {
        switch self {
        case .connection:
            "It could not be taken back: a photo of it is only on the server, which could not be reached. Nothing was changed."
        case .photoGone:
            "It could not be taken back: a photo of it is neither on this iPhone nor on the server any more. Nothing was changed."
        default:
            "It could not be taken back. \(localizedDescription)"
        }
    }

    private static func inBrackets(_ reason: String?) -> String {
        reason.map { " (\($0))" } ?? ""
    }

    private static func wait(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        return minutes == 1 ? "a minute" : "\(minutes) minutes"
    }
}
