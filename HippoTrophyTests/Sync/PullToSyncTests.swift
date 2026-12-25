import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// Pulling a list down: whom it asks, and what it says where it was in vain.
@MainActor
struct PullToSyncTests {
    private let phone: ServerCenterTests.Phone
    private let server = FakeSyncHTTP()
    private let webDAV = FakeWebDAV()
    private let backup: SyncCenter
    private let pull: PullToSync
    private let words = Words()

    /// What the list said under its wheel.
    @MainActor private final class Words {
        /// Whether the sync outlasts the list's patience.
        var syncIsSlow = false
        /// While it was held down to be read.
        var read: [PullStage] = []
        /// As it went back up.
        var last: PullStage?
        var stage: () -> PullStage = { .idle }

        func pause(_ duration: Duration) async {
            switch duration {
            case PullToSync.patience: while !syncIsSlow, !Task.isCancelled { await Task.yield() }
            case PullToSync.goingUp: last = stage()
            default: read.append(stage())
            }
        }

        func atTheEnd() async -> PullStage? {
            while last == nil { await Task.yield() }
            return last
        }
    }

    init() throws {
        let phone = try ServerCenterTests.Phone()
        let password = Locked<String?>(nil)
        let backup = SyncCenter(
            defaults: phone.defaults, secrets: SyncSecrets(read: { password.value }, write: { password.value = $0; return true }),
            session: webDAV.session, workoutRunning: { phone.isTraining }, now: { phone.now }
        )
        self.phone = phone
        self.backup = backup
        pull = PullToSync(server: phone.center, backup: backup, isTraining: { phone.isTraining }, pause: { [words] in await words.pause($0) })
        words.stage = { [unowned pull] in pull.stage }
        try phone.addWorkout("Morning")
    }

    private func connectServer() async throws {
        try await phone.connect(to: server)
        server.forgetRequests()
    }

    private func connectBackup() async throws {
        #expect(await backup.connect(address: webDAV.address, user: webDAV.user, password: webDAV.password) == nil)
    }

    private var namesOnServer: [String] {
        get throws { try #require(try server.server.content()).workouts.values.map(\.name).sorted() }
    }

    // MARK: Whom it asks

    @Test func withoutAServerThereIsNothingToPull() async throws {
        #expect(!pull.isOffered)
        await pull.pull(in: phone.context)
        #expect(server.asked.isEmpty && webDAV.log.isEmpty && pull.note == nil)
        try await connectBackup()
        #expect(pull.isOffered)
        backup.disconnect()
        #expect(!pull.isOffered)
        try await connectServer()
        #expect(pull.isOffered)
    }

    @Test func aPullBringsWhatIsHereToTheServerAndWhatIsThereHere() async throws {
        try await connectServer()
        let other = try ServerCenterTests.Phone()
        try await other.connect(to: server)
        try other.addWorkout("Noon")
        await other.center.sync()
        try phone.addWorkout("Evening")

        await pull.pull(in: phone.context)
        #expect(try phone.workouts == ["Evening", "Morning", "Noon"])
        #expect(try namesOnServer == ["Evening", "Morning", "Noon"])
        #expect(pull.note == nil)
    }

    /// With both, the backup has in it what the server just sent.
    @Test func theBackupComesAfterTheServer() async throws {
        try await connectServer()
        try await connectBackup()
        let other = try ServerCenterTests.Phone()
        try await other.connect(to: server)
        try other.addWorkout("Noon")
        await other.center.sync()

        await pull.pull(in: phone.context)
        let up = try await backup.downloadBackup().get()
        #expect(try BackupPackage.read(from: up.data).file.workouts?.map(\.name).sorted() == ["Morning", "Noon"])
    }

    @Test func aPullWithoutAChangeUploadsNoBackupAgain() async throws {
        try await connectBackup()
        await pull.pull(in: phone.context)
        let puts = webDAV.log.count { $0.hasPrefix("PUT") }
        await pull.pull(in: phone.context)
        #expect(webDAV.log.count { $0.hasPrefix("PUT") } == puts)
        #expect(pull.note == nil)
    }

    // MARK: What the list says under its wheel

    @Test(arguments: [true, false]) func aPullThatGotThroughSaysSynced(slowly: Bool) async throws {
        try await connectServer()
        words.syncIsSlow = slowly
        phone.now += 60
        await pull.pull(in: phone.context)
        #expect(words.read == [.synced])
        #expect(await words.atTheEnd() == .synced)
        while pull.stage != .idle { await Task.yield() }
    }

    @Test func withABackupAloneItSaysSoToo() async throws {
        try await connectBackup()
        await pull.pull(in: phone.context)
        #expect(words.read == [.synced])
    }

    /// A quick one says nothing on the way: the card says why it was in vain.
    @Test(arguments: [true, false]) func onlyASlowPullSaysSyncingAndAFailedOneNeverSynced(slowly: Bool) async throws {
        try await connectServer()
        words.syncIsSlow = slowly
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        phone.now += 60
        await pull.pull(in: phone.context)
        #expect(words.read.isEmpty && pull.note != nil)
        #expect(await words.atTheEnd() == (slowly ? .syncing : .idle))
    }

    /// Nothing failed, but nothing is synced either.
    @Test func aPullThatWaitsForAnOpenPageNeverSaysSynced() async throws {
        try await connectServer()
        phone.isEditing = true
        phone.now += 60
        await pull.pull(in: phone.context)
        #expect(words.read.isEmpty)
        #expect(await words.atTheEnd() != .synced)
        phone.isEditing = false
        let before = phone.center.state.lastSync
        while phone.center.state.lastSync == before || phone.center.isSyncing { await Task.yield() }
    }

    @Test func duringAWorkoutTheListSaysNothing() async throws {
        try await connectServer()
        phone.isTraining = true
        await pull.pull(in: phone.context)
        #expect(words.read.isEmpty && words.last == nil && pull.stage == .idle)
    }

    // MARK: What it says

    @Test(arguments: [true, false]) func duringAWorkoutItAsksNobodyAndSaysSo(withBackup: Bool) async throws {
        try await connectServer()
        if withBackup { try await connectBackup() }
        let log = webDAV.log
        phone.isTraining = true
        await pull.pull(in: phone.context)
        #expect(server.asked.isEmpty && webDAV.log == log)
        #expect(pull.note == .workoutRuns)
        phone.isTraining = false
        #expect(pull.note == nil, "over, it is no longer so")
    }

    @Test func itSaysWhatKeptItFromGettingThroughUntilARunDoes() async throws {
        try await connectServer()
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await pull.pull(in: phone.context)
        #expect(pull.note == .failed(server: .connection(.unreachable), backup: nil))
        #expect(pull.note?.warnings == [SyncProblem.unreachable.localizedDescription])

        // The app tries by itself: still away, then back.
        await phone.center.sync()
        #expect(pull.note != nil)
        server.instead = { _ in nil }
        await phone.center.sync()
        #expect(pull.note == nil)
    }

    @Test func whatTheAppTriesByItselfSaysNothing() async throws {
        try await connectServer()
        await pull.pull(in: phone.context)
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await phone.center.sync()
        #expect(phone.center.state.lastError != nil && pull.note == nil)
    }

    /// What went wrong the time before is not said of a run that only waits.
    @Test func aRunThatWaitsForAnOpenPageIsNoFailure() async throws {
        try await connectServer()
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await phone.center.sync()
        server.instead = { _ in nil }
        phone.isEditing = true
        await pull.pull(in: phone.context)
        #expect(pull.note == nil)
        // Closed, the run it waited with comes by itself. Not longer than
        // this test: the phone is gone after it.
        phone.isEditing = false
        while phone.center.state.lastError != nil || phone.center.isSyncing { await Task.yield() }
    }

    @Test func closedItIsGoneAndTheNextPullSaysItAgain() async throws {
        try await connectServer()
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await pull.pull(in: phone.context)
        pull.close()
        #expect(pull.note == nil)
        await pull.pull(in: phone.context)
        #expect(pull.note != nil)
    }

    /// The app has a reminder for what it waits for. Closed, a pull brings it
    /// back instead of a second card.
    @Test func aPullBringsTheReminderBack() async throws {
        try await connectServer()
        server.change(password: "another")
        await phone.center.sync()
        phone.center.closeReminder()
        #expect(phone.center.reminder == nil)
        await pull.pull(in: phone.context)
        #expect(phone.center.reminder != nil && pull.note == nil)
    }

    @Test func aDisconnectedServerIsNotSpokenOf() async throws {
        try await connectServer()
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await pull.pull(in: phone.context)
        await phone.center.disconnect()
        #expect(pull.note == nil)
    }

    @Test func aBackupThatFailsIsSaidUntilItIsUp() async throws {
        try await connectBackup()
        webDAV.forcedStatus = 503
        await pull.pull(in: phone.context)
        #expect(pull.note == .failed(server: nil, backup: .server(503)))
        webDAV.forcedStatus = nil
        await backup.sync(.automatic, in: phone.context)
        #expect(pull.note == nil)
    }

    /// SwiftUI ends the task of a pull when the list is drawn anew.
    @Test func aListThatGoesAwayDoesNotCutTheBackupOff() async throws {
        try await connectBackup()
        let list = Task { await pull.pull(in: phone.context) }
        list.cancel()
        await list.value
        #expect(pull.note == nil && backup.state.lastError == nil && backup.state.lastUpload != nil)
    }

    /// Connected to a server with somebody's backup on it, the user has to
    /// say which one counts.
    @Test func anotherBackupOnTheServerIsSaidUntilTheUserDecides() async throws {
        try await connectBackup()
        await pull.pull(in: phone.context)
        backup.disconnect()
        try await connectBackup()
        await pull.pull(in: phone.context)
        #expect(pull.note == .failed(server: nil, backup: .foreignBackup))
        await backup.sync(.replaceServer, in: phone.context)
        #expect(pull.note == nil)
    }

    // MARK: The note alone

    @Test func whatGotThroughNeedsNoWord() {
        for outcome in [SyncCenter.Outcome.uploaded, .unchanged, .off] {
            #expect(PullNote(server: nil, backup: outcome) == nil)
        }
        #expect(PullNote(server: nil, backup: nil) == nil)
        #expect(PullNote(server: .signedOut, backup: nil) == nil)
    }

    @Test func aWorkoutBegunMeanwhileIsNoFailure() {
        #expect(PullNote(server: nil, backup: .workoutRunning) == .workoutRuns)
        #expect(PullNote(server: .busy, backup: .workoutRunning) == .failed(server: .busy, backup: nil))
    }

    @Test func theSameTroubleWithBothIsSaidOnce() {
        let away = PullNote(server: .connection(.unreachable), backup: .failed(.unreachable))
        #expect(away?.warnings.count == 1)
        let different = PullNote(server: .busy, backup: .failed(.credentials))
        #expect(different?.warnings == [ServerProblem.busy.localizedDescription, SyncProblem.credentials.localizedDescription])
    }
}
