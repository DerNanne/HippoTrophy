import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// What the app knows of its server, between the runs: signed in and out,
/// asked and answered, and when a run waits. The runs themselves are
/// `SyncRunTests`.
@MainActor
struct ServerCenterTests {
    /// One iPhone with the app on it.
    @MainActor
    final class Phone {
        let container: ModelContainer
        let defaults: UserDefaults
        let token = Locked<String?>(nil)
        let device = Locked<String?>(nil)
        let folder: URL
        var isLocked = Locked(false)
        var isTraining = false
        var isEditing = false
        var isHeld = false
        var now = Date(timeIntervalSinceReferenceDate: 815_000_000)
        private(set) var pauses = 0
        /// Called while the app waits for the user to be done.
        var whilePausing: () -> Void = {}
        private(set) var center: ServerCenter!
        /// Its Apple Health.
        let shelf = FakeHealth()
        private(set) var health: HealthKeeper!

        var context: ModelContext { container.mainContext }

        init() throws {
            let suite = "ServerCenterTests-\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suite))
            let place = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            folder = place.appending(path: "Sync", directoryHint: .isDirectory)
            container = try AppSchema.openStore(at: place.appending(path: "phone.store", directoryHint: .notDirectory))
            container.mainContext.autosaveEnabled = false
            launch()
        }

        /// The app is opened, or opened again.
        func launch() {
            health = HealthKeeper(shelf: shelf, defaults: defaults)
            center = ServerCenter(
                defaults: defaults, token: entry(token), device: entry(device), folder: folder, session: FakeSyncHTTP.session,
                health: health,
                isTraining: { [unowned self] in isTraining }, isEditing: { [unowned self] in isEditing },
                isHeld: { [unowned self] in isHeld }, build: 40,
                now: { [unowned self] in now },
                pause: { [unowned self] _ in
                    pauses += 1
                    whilePausing()
                    await Task.yield()
                }
            )
            center.start(with: container)
            // As in the app: only once the store is in order.
            health.start()
        }

        private func entry(_ kept: Locked<String?>) -> KeychainEntry {
            let isLocked = isLocked
            return KeychainEntry(
                read: {
                    if isLocked.value { throw KeychainEntry.Failure(status: errSecInteractionNotAllowed) }
                    return kept.value
                },
                write: {
                    if isLocked.value { throw KeychainEntry.Failure(status: errSecInteractionNotAllowed) }
                    kept.value = $0
                }
            )
        }

        func addWorkout(_ name: String) throws {
            context.insert(WorkoutSession(name: name, date: Date(timeIntervalSinceReferenceDate: 800_000_000)))
            try context.save()
        }

        func addMachineWithPhoto() throws {
            let machine = Machine(name: "Leg Press")
            context.insert(machine)
            machine.setPhoto(SyncTestDevice.photo(1), in: context)
            try context.save()
        }

        var workouts: [String] {
            get throws { try context.fetch(FetchDescriptor<WorkoutSession>()).map(\.name).sorted() }
        }

        func connect(to server: FakeSyncHTTP) async throws {
            #expect(await center.connect(address: server.address, user: "alex", password: server.password) == nil)
            await center.sync()
        }
    }

    let server = FakeSyncHTTP()

    private func content() throws -> SyncDocument { try #require(try server.server.content()) }

    // MARK: Connecting

    @Test func aFirstIPhonePutsUpWhatItHasAndASecondGetsIt() async throws {
        let (one, other) = (try Phone(), try Phone())
        try one.addWorkout("Morning")
        try await one.connect(to: server)
        #expect(one.center.isOn && !one.center.waitsForUser && !one.center.isSyncing)
        #expect(one.center.state == ServerCenter.State(lastSync: Date(timeIntervalSinceReferenceDate: 815_000_000)))
        try await other.connect(to: server)
        #expect(try other.workouts == ["Morning"])
        #expect(try content().writes.count == 1)
    }

    /// Not in the defaults either, which are in every backup of the device.
    @Test func thePasswordIsKeptNowhere() async throws {
        let phone = try Phone()
        try phone.addWorkout("Morning")
        try await phone.connect(to: server)
        let token = try #require(phone.token.value)
        #expect(server.tokens == [token])
        let kept = "\(phone.defaults.dictionaryRepresentation())"
        #expect(!kept.contains(server.password) && !kept.contains(token))
        for file in try FileManager.default.contentsOfDirectory(at: phone.folder, includingPropertiesForKeys: nil) {
            let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
            #expect(!text.contains(server.password) && !text.contains(token))
        }
    }

    @Test func aWrongPasswordLeavesNothingBehind() async throws {
        let phone = try Phone()
        #expect(await phone.center.connect(address: server.address, user: "alex", password: "guess") == .wrongLogin)
        #expect(!phone.center.isOn && phone.token.value == nil)
        phone.launch()
        #expect(!phone.center.isOn)
    }

    @Test func thePasswordGoesToNoServerThatIsNotOne() async throws {
        let phone = try Phone()
        server.instead = { _ in FakeSyncHTTP.Answer(status: 200, body: Data("<html>".utf8)) }
        #expect(await phone.center.connect(address: server.address, user: "alex", password: server.password) == .notAServer)
        #expect(server.asked == ["GET /api/version"])
        #expect(await phone.center.connect(address: "http://example.test", user: "alex", password: "x") == .address(.notHTTPS))
    }

    @Test func itIsStillConnectedInTheNextLife() async throws {
        let phone = try Phone()
        try await phone.connect(to: server)
        phone.launch()
        #expect(phone.center.connection?.user == "alex")
        #expect(phone.center.state.lastSync != nil)
        try phone.addWorkout("Morning")
        await phone.center.sync()
        #expect(try content().workouts.count == 1)
    }

    @Test func disconnectingForgetsTheServerAndKeepsTheData() async throws {
        let phone = try Phone()
        try phone.addWorkout("Morning")
        try await phone.connect(to: server)
        await phone.center.disconnect()
        #expect(!phone.center.isOn && phone.token.value == nil)
        #expect(!FileManager.default.fileExists(atPath: phone.folder.path))
        #expect(try phone.workouts == ["Morning"])
        while !server.tokens.isEmpty { await Task.yield() }
        phone.launch()
        #expect(!phone.center.isOn && phone.center.state == ServerCenter.State())

        // Connected again, it is asked like any other that has data.
        try phone.addWorkout("Evening")
        try await phone.connect(to: server)
        #expect(phone.center.waitsForUser)
    }

    /// What is left of an earlier connection says nothing about the new one:
    /// gone on from there, what was deleted here since would go there too.
    @Test func connectingBeginsAnew() async throws {
        let phone = try Phone()
        try phone.addWorkout("Morning")
        try phone.addWorkout("Evening")
        try await phone.connect(to: server)
        phone.defaults.removeObject(forKey: SettingsKey.server)
        phone.launch()
        #expect(!phone.center.isOn && FileManager.default.fileExists(atPath: phone.folder.path))
        phone.context.delete(try #require(try phone.context.fetch(FetchDescriptor<WorkoutSession>()).first))
        try await phone.connect(to: server)
        #expect(phone.center.question != nil)
        #expect(try content().workouts.count == 2)
    }

    @Test func disconnectingEndsARunThatIsGoingOn() async throws {
        let phone = try Phone()
        try phone.addWorkout("Morning")
        #expect(await phone.center.connect(address: server.address, user: "alex", password: server.password) == nil)
        let run = Task { await phone.center.sync() }
        while !phone.center.isSyncing { await Task.yield() }
        await phone.center.disconnect()
        await run.value
        #expect(!phone.center.isOn && !phone.center.isSyncing)
        #expect(phone.center.state == ServerCenter.State())
        #expect(!FileManager.default.fileExists(atPath: phone.folder.path))
    }

    // MARK: Signed out

    @Test func aNewPasswordAsksForItAndGoesOnWhereItWas() async throws {
        let phone = try Phone()
        try phone.addWorkout("Morning")
        try await phone.connect(to: server)
        server.change(password: "another")
        try phone.addWorkout("Evening")
        await phone.center.sync()
        #expect(phone.center.state.isSignedOut && phone.center.waitsForUser)

        // Nobody asks the server again and again.
        server.forgetRequests()
        await phone.center.sync()
        #expect(server.asked.isEmpty)

        #expect(await phone.center.signInAgain(password: "change-me") == .wrongLogin)
        #expect(await phone.center.signInAgain(password: "another") == nil)
        await phone.center.sync()
        #expect(!phone.center.waitsForUser && phone.center.state.lastError == nil)
        #expect(try content().workouts.count == 2)
    }

    /// The defaults and the sync's files come along in a backup of the
    /// device, the keychain does not.
    @Test func anIPhoneSetUpFromABackupSignsInForItself() async throws {
        let phone = try Phone()
        try phone.addWorkout("Morning")
        try await phone.connect(to: server)
        let old = try #require(phone.device.value)
        (phone.token.value, phone.device.value) = (nil, nil)
        phone.launch()
        await phone.center.sync()
        #expect(phone.center.state.isSignedOut)
        #expect(await phone.center.signInAgain(password: server.password) == nil)
        try phone.addWorkout("Evening")
        await phone.center.sync()
        #expect(phone.device.value != old)
        #expect(try content().writes.count == 2)
        #expect(try phone.workouts == ["Evening", "Morning"])
    }

    /// Before the first unlock the keychain gives nothing out. That is no
    /// reason to make a new device, or to call the old one signed out.
    @Test func aLockedKeychainIsNotAnEmptyOne() async throws {
        let phone = try Phone()
        try phone.addWorkout("Morning")
        try await phone.connect(to: server)
        let device = phone.device.value
        phone.isLocked.value = true
        for isNewLife in [false, true] {
            if isNewLife { phone.launch() }
            await phone.center.sync()
            #expect(!phone.center.state.isSignedOut && phone.center.state.lastError != nil)
        }
        phone.isLocked.value = false
        await phone.center.sync()
        #expect(phone.center.state.lastError == nil)
        #expect(phone.device.value == device)
    }

    // MARK: Asked

    private func twoWithData() async throws -> (Phone, Phone) {
        let (one, other) = (try Phone(), try Phone())
        try one.addWorkout("Morning")
        try await one.connect(to: server)
        try other.addWorkout("Evening")
        try other.addWorkout("Noon")
        try await other.connect(to: server)
        return (one, other)
    }

    @Test func whereBothHaveDataItSaysWhatEachHas() async throws {
        let (_, other) = try await twoWithData()
        guard case .whoseData(let here, let onServer) = other.center.question else {
            Issue.record("did not ask")
            return
        }
        #expect(here.workouts == 2 && onServer.workouts == 1)
        #expect(onServer.lastWorkout == Date(timeIntervalSinceReferenceDate: 800_000_000))
        #expect(other.center.state.lastSync == nil)
        #expect(try other.workouts == ["Evening", "Noon"])
    }

    @Test(arguments: [SyncAnchor.Choice.server, .device]) func theChoiceStands(choice: SyncAnchor.Choice) async throws {
        let (one, other) = try await twoWithData()
        await other.center.sync(choosing: choice)
        #expect(!other.center.waitsForUser)
        let kept = choice == .server ? ["Morning"] : ["Evening", "Noon"]
        #expect(try other.workouts == kept)
        await one.center.sync()
        #expect(try one.workouts == kept)
    }

    /// The first answer stands although the run did not get to its end. Asked
    /// again, the user would believe that another one still counts.
    @Test(arguments: [SyncAnchor.Choice.server, .device]) func aChoiceOnceTakenIsNotOfferedAgain(choice: SyncAnchor.Choice) async throws {
        let (one, other) = (try Phone(), try Phone())
        try one.addWorkout("Morning")
        try one.addMachineWithPhoto()
        try await one.connect(to: server)
        try other.addWorkout("Evening")
        try await other.connect(to: server)
        #expect(other.center.question != nil)
        server.instead = { request in
            let path = request.url?.path ?? ""
            if path.hasPrefix("/api/photos/") || request.httpMethod == "PUT" { throw URLError(.networkConnectionLost) }
            return nil
        }
        await other.center.sync(choosing: choice)
        #expect(other.center.state.lastError != nil)
        #expect(try other.workouts == ["Evening"] && content().workouts.values.map(\.name) == ["Morning"], "nothing is done yet")
        #expect(other.center.question == nil)

        server.instead = { _ in nil }
        await other.center.sync()
        let kept = choice == .server ? ["Morning"] : ["Evening"]
        #expect(try other.workouts == kept && content().workouts.values.map(\.name) == kept)
    }

    /// Where the run did not even get to the question, it is still open.
    @Test func aQuestionStaysWhereTheNextRunDoesNotGetToIt() async throws {
        let (_, other) = try await twoWithData()
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await other.center.sync()
        #expect(other.center.waitsForUser && other.center.state.lastError != nil)
        server.instead = { _ in nil }
        await other.center.sync(choosing: .device)
        #expect(!other.center.waitsForUser)
    }

    @Test(arguments: [true, false]) func aLotOfDeletionsWaitForTheAnswer(deletes: Bool) async throws {
        let phone = try Phone()
        for number in 1...6 { try phone.addWorkout("Workout \(number)") }
        try await phone.connect(to: server)
        for workout in try phone.context.fetch(FetchDescriptor<WorkoutSession>()) { phone.context.delete(workout) }
        await phone.center.sync()
        guard case .deletions(let deletions, let here, let onServer) = phone.center.question else {
            Issue.record("did not ask")
            return
        }
        #expect(here.count == 0)
        #expect(onServer.groups.map(\.kind) == [.workouts])
        #expect(onServer.groups.first?.items.map(\.name) == (1...6).map { "Workout \($0)" })
        #expect(try content().workouts.count == 6)

        await phone.center.answer(deletions, deletes: deletes)
        #expect(phone.center.question == nil)
        #expect(try phone.workouts.count == (deletes ? 0 : 6))
        #expect(try content().workouts.count == (deletes ? 0 : 6))
    }

    // MARK: When

    @Test func whileSomethingIsEditedItWaitsAndThenRuns() async throws {
        let phone = try Phone()
        try await phone.connect(to: server)
        try phone.addWorkout("Morning")
        phone.isEditing = true
        phone.whilePausing = { [unowned phone] in if phone.pauses == 3 { phone.isEditing = false } }
        server.forgetRequests()
        phone.center.syncAfterChanges()
        while phone.pauses < 3 { await Task.yield() }
        while try server.server.content()?.workouts.count != 1 || phone.center.isSyncing { await Task.yield() }
        #expect(phone.center.state.lastError == nil)
    }

    /// The end of the workout asks for a run. Until then nobody has to look.
    @Test func duringAWorkoutItRestsAndDoesNotLookForTheEnd() async throws {
        let phone = try Phone()
        try await phone.connect(to: server)
        try phone.addWorkout("Morning")
        phone.isTraining = true
        server.forgetRequests()
        await phone.center.sync()
        #expect(server.asked.isEmpty && phone.pauses == 0)
        phone.isTraining = false
        await phone.center.sync()
        #expect(try content().workouts.count == 1)
    }

    @Test func whatIsAskedForDuringARunIsDoneAfterIt() async throws {
        let phone = try Phone()
        try await phone.connect(to: server)
        try phone.addWorkout("Morning")
        var isFirst = true
        server.instead = { [unowned phone] request in
            if request.httpMethod == "PUT", isFirst {
                isFirst = false
                try phone.addWorkout("Evening")
                Task { await phone.center.sync() }
            }
            return nil
        }
        await phone.center.sync()
        #expect(try content().workouts.count == 2)
        #expect(!phone.center.isSyncing)
    }

    /// The app goes away while a run is going on: it has the system's time
    /// for as long as that takes, not for a moment.
    @Test func whoeverAsksDuringARunWaitsForItsEnd() async throws {
        let phone = try Phone()
        try phone.addWorkout("Morning")
        #expect(await phone.center.connect(address: server.address, user: "alex", password: server.password) == nil)
        let first = Task { await phone.center.sync() }
        while !phone.center.isSyncing { await Task.yield() }
        await phone.center.sync()
        #expect(!phone.center.isSyncing && phone.center.state.lastSync != nil)
        await first.value
    }

    @Test func offlineItSaysSoAndTriesAgain() async throws {
        let phone = try Phone()
        try await phone.connect(to: server)
        try phone.addWorkout("Morning")
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await phone.center.sync()
        #expect(phone.center.state.lastError != nil && !phone.center.waitsForUser)
        server.instead = { _ in nil }
        await phone.center.sync()
        #expect(phone.center.state.lastError == nil)
        #expect(try content().workouts.count == 1)
    }

    // MARK: Values without a field

    private func leaveARun(on phone: Phone) throws {
        try CatalogSync.run(in: phone.context, defaults: phone.defaults)
        let running = try #require(try phone.context.fetch(FetchDescriptor<ExerciseDefinition>()).first { $0.catalogKey == "running" })
        try ExtraValuesTests.leave(ImportSamples.run(), on: running, in: phone.context)
    }

    private func ownExercises(on phone: Phone) throws -> [String] {
        try phone.context.fetch(FetchDescriptor<ExerciseDefinition>()).filter { !$0.isCatalog }.map(\.name)
    }

    /// Only after a sync got through, and with it to the other iPhone.
    @Test func valuesWithoutAFieldAreSettledOnceItIsSynced() async throws {
        let (first, second) = (try Phone(), try Phone())
        try leaveARun(on: first)
        #expect(await first.center.connect(address: server.address, user: "alex", password: server.password) == nil)
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await first.center.sync()
        #expect(try ownExercises(on: first).isEmpty)
        server.instead = { _ in nil }
        await first.center.sync()
        #expect(try ownExercises(on: first) == ["Running"])
        #expect(try content().exercises.values.map(\.name) == ["Running"], "sent along at once")
        try await second.connect(to: server)
        #expect(try ownExercises(on: second) == ["Running"])
        #expect(!ExtraValues.areDue(defaults: second.defaults))
    }

    /// What an older app on another iPhone still leaves behind.
    @Test func whatASyncBringsIsLookedAtAgain() async throws {
        let (first, second) = (try Phone(), try Phone())
        for phone in [first, second] {
            try CatalogSync.run(in: phone.context, defaults: phone.defaults)
            try await phone.connect(to: server)
        }
        #expect(!ExtraValues.areDue(defaults: second.defaults))
        try leaveARun(on: first)
        await first.center.sync()
        #expect(try ownExercises(on: first).isEmpty, "nothing came to it")
        await second.center.sync()
        #expect(try ownExercises(on: second) == ["Running"])
        await first.center.sync()
        #expect(try ownExercises(on: first) == ["Running"])
    }

    /// Not while something is open that rests on what the store says.
    @Test func whatIsBeingEditedIsNotSettledUnderIt() async throws {
        let phone = try Phone()
        try leaveARun(on: phone)
        // Opened while the run was on its way, and left a moment later.
        server.instead = { [unowned phone] request in
            if request.httpMethod == "PUT" { phone.isEditing = true }
            return nil
        }
        var found: [String]?
        phone.whilePausing = { [unowned phone, server] in
            if phone.pauses == 1 { found = try? ownExercises(on: phone) }
            guard phone.pauses == 3 else { return }
            server.instead = { _ in nil }
            phone.isEditing = false
        }
        try await phone.connect(to: server)
        while phone.pauses < 3 { await Task.yield() }
        while try ownExercises(on: phone).isEmpty || phone.center.isSyncing { await Task.yield() }
        #expect(found == [])
        #expect(try ownExercises(on: phone) == ["Running"])
    }

    @Test func withoutAServerNothingIsDone() async throws {
        let phone = try Phone()
        try phone.addWorkout("Morning")
        phone.center.syncAfterChanges()
        phone.center.syncWhatCame()
        await phone.center.sync()
        #expect(phone.center.state == ServerCenter.State())
        #expect(phone.device.value == nil)
        #expect(!FileManager.default.fileExists(atPath: phone.folder.path))
    }

    /// Each device says for itself whether it has health data.
    @Test func healthDataFollowsTheSettingOfThisIPhone() async throws {
        let phone = try Phone()
        let workout = WorkoutSession(name: "Morning", date: Date(timeIntervalSinceReferenceDate: 800_000_000))
        phone.context.insert(workout)
        workout.energy = BurnedEnergy(active: 300, resting: 40)
        phone.defaults.set(false, forKey: SettingsKey.syncsHealthData)
        try await phone.connect(to: server)
        #expect(try content().workouts.count == 1 && content().measurements.isEmpty)
        phone.defaults.set(true, forKey: SettingsKey.syncsHealthData)
        await phone.center.sync()
        #expect(try content().measurements.count == 1)
    }
}

@MainActor
struct OpenEditsTests {
    @Test func aPageThatHoldsTheSyncDoesUntilItIsLeft() {
        var isCovered = false
        let edits = OpenEdits(isCovered: { isCovered })
        let (one, other) = (UUID(), UUID())
        #expect(!edits.areThere)
        edits.hold(one)
        edits.hold(one)
        edits.hold(other)
        edits.release(one)
        #expect(edits.areThere)
        edits.release(other)
        #expect(!edits.areThere)
        isCovered = true
        #expect(edits.areThere)
    }

    /// What lies over the app is in nobody's way but the sync's.
    @Test func onlyAPageThatWritesBackHoldsWhatIsTakenBack() {
        let edits = OpenEdits(isCovered: { true })
        let page = UUID()
        #expect(edits.areThere && !edits.isHeld)
        edits.hold(page)
        #expect(edits.isHeld)
        edits.release(page)
        #expect(!edits.isHeld)
    }

    /// It lies over the app like any other sheet.
    @Test func theServersOwnPageDoesNotHoldIt() {
        let edits = OpenEdits(isCovered: { true })
        let (page, list, editor) = (UUID(), UUID(), UUID())
        edits.serverPageAppeared(page)
        #expect(!edits.areThere)
        edits.serverPageAppeared(list)
        edits.serverPageDisappeared(page)
        #expect(!edits.areThere)
        edits.hold(editor)
        #expect(edits.areThere)
        edits.release(editor)
        edits.serverPageDisappeared(list)
        #expect(edits.areThere)
    }
}
