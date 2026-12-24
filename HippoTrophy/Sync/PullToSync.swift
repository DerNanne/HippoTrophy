import Observation
import SwiftData
import SwiftUI

/// What a pull on a list came to, where the list does not show it. That it
/// got through goes without saying.
enum PullNote: Equatable {
    /// Nothing is synced during a workout.
    case workoutRuns
    /// What kept the server or the WebDAV backup from getting through.
    case failed(server: ServerProblem?, backup: SyncProblem?)

    /// - Parameters:
    ///   - server: what stopped the run with the server. Being signed out is
    ///     no news here: the app has a reminder of its own for it.
    ///   - backup: what the WebDAV backup came to; nil where there is none.
    init?(server: ServerProblem?, backup: SyncCenter.Outcome?) {
        let server = server == .signedOut ? nil : server
        let problem: SyncProblem? = switch backup {
        case .failed(let problem): problem
        case .waitingForDecision: .foreignBackup
        case .uploaded, .unchanged, .workoutRunning, .off, nil: nil
        }
        if server != nil || problem != nil {
            self = .failed(server: server, backup: problem)
        } else if backup == .workoutRunning {
            self = .workoutRuns
        } else {
            return nil
        }
    }

    /// Each once: both may be on the same machine, and that one be away.
    var warnings: [String] {
        guard case .failed(let server, let backup) = self else { return [] }
        let texts = [server?.localizedDescription, backup?.localizedDescription].compactMap(\.self)
        return texts.count == 2 && texts[0] == texts[1] ? [texts[0]] : texts
    }
}

/// Pulling a list down: one run right now with whatever is set up to sync
/// with, and a word on what kept it from getting through. The runs the app
/// starts by itself say that in the settings only.
@MainActor
@Observable
final class PullToSync {
    static let shared = PullToSync(server: .shared, backup: .shared)

    /// Without a server there is nothing to pull for.
    var isOffered: Bool { server.isOn || backup.isOn }

    /// What the last pull came to, until it is closed or no longer so.
    var note: PullNote? {
        switch said {
        case .workoutRuns:
            return isTraining() ? said : nil
        case .failed(let problem, let backupProblem):
            return PullNote(
                server: server.lastProblem == problem ? problem : nil,
                backup: backupProblem.flatMap { stillHolds($0) ? .failed($0) : nil }
            )
        case nil:
            return nil
        }
    }

    private var said: PullNote?
    @ObservationIgnored private let server: ServerCenter
    @ObservationIgnored private let backup: SyncCenter
    @ObservationIgnored private let isTraining: @MainActor () -> Bool

    init(
        server: ServerCenter, backup: SyncCenter,
        isTraining: @escaping @MainActor () -> Bool = { RunningWorkoutCenter.shared.running != nil }
    ) {
        self.server = server
        self.backup = backup
        self.isTraining = isTraining
    }

    /// Back once both are through, in a task of its own: SwiftUI ends the one
    /// of a pull when the list is drawn anew, and an upload would end with it.
    func pull(in context: ModelContext) async {
        await Task { await run(in: context) }.value
    }

    /// The server first: what came from there is then in the backup.
    private func run(in context: ModelContext) async {
        said = nil
        guard !isTraining() else {
            said = .workoutRuns
            return
        }
        if server.isOn { await server.sync() }
        let outcome = backup.isOn ? await backup.sync(.automatic, in: context) : nil
        said = PullNote(server: server.isOn ? server.lastProblem : nil, backup: outcome)
        // Closed before, it is what the pull was in vain for.
        if server.waitsForUser { server.remindAgain() }
    }

    func close() { said = nil }

    private func stillHolds(_ problem: SyncProblem) -> Bool {
        guard backup.isOn else { return false }
        return problem == .foreignBackup ? backup.state.foreignBackupOnServer : backup.state.lastError == problem.localizedDescription
    }
}

extension View {
    /// Pulled down, the list syncs. It goes onto the list alone: a strip of
    /// chips in a bar above it would be pulled just the same. Pages and sheets
    /// opened from the list do not take it over.
    func pullsToSync(_ isOn: Bool = true) -> some View { modifier(PullsToSync(isOn: isOn)) }
}

private struct PullsToSync: ViewModifier {
    let isOn: Bool
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        if isOn, PullToSync.shared.isOffered {
            content.refreshable { await PullToSync.shared.pull(in: modelContext) }
        } else {
            content
        }
    }
}
