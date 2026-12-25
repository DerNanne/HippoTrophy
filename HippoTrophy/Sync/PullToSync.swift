import Observation
import SwiftData
import SwiftUI

/// Where a pull on a list is, for the words under its wheel.
enum PullStage: Equatable {
    case idle, syncing, synced

    var title: String {
        switch self {
        case .idle: "Pull to sync"
        case .syncing: "Syncing…"
        case .synced: "Synced"
        }
    }
}

/// What kept a pull on a list from getting through. That it did, the list
/// says itself, under its wheel.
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

    private(set) var stage = PullStage.idle

    /// How long a sync goes on before the list says so. A server at home
    /// answers sooner, and then "Synced" is all there is to say.
    static let patience = Duration.seconds(0.3)
    /// How long "Synced" stands before the list goes back up: a glance, so
    /// that a quick sync feels quick.
    static let readingTime = Duration.seconds(0.35)
    /// Until the list is back up and its words are out of sight.
    static let goingUp = Duration.seconds(0.6)

    private var said: PullNote?
    @ObservationIgnored private var clearing: Task<Void, Never>?
    @ObservationIgnored private let server: ServerCenter
    @ObservationIgnored private let backup: SyncCenter
    @ObservationIgnored private let isTraining: @MainActor () -> Bool
    @ObservationIgnored private let pause: @MainActor (Duration) async -> Void

    init(
        server: ServerCenter, backup: SyncCenter,
        isTraining: @escaping @MainActor () -> Bool = { RunningWorkoutCenter.shared.running != nil },
        pause: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.server = server
        self.backup = backup
        self.isTraining = isTraining
        self.pause = pause
    }

    /// Back once both are through and that could be seen, in a task of its own:
    /// SwiftUI ends the one of a pull when the list is drawn anew, and an
    /// upload would end with it.
    func pull(in context: ModelContext) async {
        await Task { await run(in: context) }.value
    }

    private func run(in context: ModelContext) async {
        said = nil
        guard !isTraining() else {
            said = .workoutRuns
            return
        }
        clearing?.cancel()
        stage = .idle
        let telling = Task {
            await pause(Self.patience)
            if !Task.isCancelled { stage = .syncing }
        }
        let gotThrough = await sync(in: context)
        telling.cancel()
        if gotThrough {
            stage = .synced
            AccessibilityNotification.Announcement(stage.title).post()
            await pause(Self.readingTime)
        }
        // Not at once: the words would change while the list goes up.
        clearing = Task {
            await pause(Self.goingUp)
            if !Task.isCancelled { stage = .idle }
        }
    }

    /// The server first: what came from there is then in the backup.
    /// - Returns: whether all there is has been synced. A run that waits for
    ///   the user, or for a page to be closed, has not failed, but has not
    ///   synced either.
    private func sync(in context: ModelContext) async -> Bool {
        let before = server.state.lastSync
        if server.isOn { await server.sync() }
        let outcome = backup.isOn ? await backup.sync(.automatic, in: context) : nil
        said = PullNote(server: server.lastProblem, backup: outcome)
        // Closed before, it is what the pull was in vain for.
        if server.waitsForUser { server.remindAgain() }
        return said == nil && !server.waitsForUser && (!server.isOn || server.state.lastSync != before)
    }

    func close() { said = nil }

    private func stillHolds(_ problem: SyncProblem) -> Bool {
        problem == .foreignBackup ? backup.state.foreignBackupOnServer : backup.state.lastError == problem.localizedDescription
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
            content
                .refreshable { await PullToSync.shared.pull(in: modelContext) }
                .background { PullTitle(text: PullToSync.shared.stage.title) }
        } else {
            content
        }
    }
}
