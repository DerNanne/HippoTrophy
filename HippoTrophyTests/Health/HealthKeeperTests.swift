import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// One entry for a workout, whoever saved it and whatever became of either.
@MainActor
struct HealthKeeperTests {
    private let start = Date(timeIntervalSinceNow: -7200)
    private let shelf = FakeHealth()
    private let defaults: UserDefaults
    private let keeper: HealthKeeper
    private let context: ModelContext

    init() throws {
        defaults = UserDefaults(suiteName: "HealthKeeperTests-\(UUID().uuidString)")!
        defaults.set(true, forKey: SettingsKey.savesToHealth)
        keeper = HealthKeeper(shelf: shelf, defaults: defaults)
        keeper.start()
        context = ModelContext(try ModelContainer(
            for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        ))
    }

    private func workout(minutes: Int? = 60) -> WorkoutSession {
        let session = WorkoutSession(name: "Push", date: start)
        session.durationSeconds = minutes.map { $0 * 60 }
        context.insert(session)
        return session
    }

    /// Saved by the watch, which counts its versions by the clock.
    private func watchSaves(_ session: WorkoutSession, from: TimeInterval = 5, to: TimeInterval = 3600, version: Int = 1_000_000) {
        shelf.arrive(StoredHealthEntry(
            workoutID: session.id, entry: HealthEntry(kind: .strength, start: start + from, end: start + to),
            version: version, isMeasured: true
        ))
    }

    @Test func aFinishedWorkoutGoesToHealth() async {
        let session = workout()
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        #expect(shelf.held[session.id]?.entry == HealthEntry(kind: .strength, start: start, end: start + 3600))
        #expect(await keeper.inHealth([session.id, UUID()]) == [session.id])
    }

    @Test func withTheSwitchOffNothingNewGoesThere() async {
        defaults.set(false, forKey: SettingsKey.savesToHealth)
        let session = workout()
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        #expect(shelf.held.isEmpty)
    }

    @Test func untilSomebodySaysItGoesWithTheHeartRate() {
        defaults.removeObject(forKey: SettingsKey.savesToHealth)
        #expect(!HealthKeeper.savesWorkouts(defaults))
        defaults.set(true, forKey: SettingsKey.measuresHeartRate)
        #expect(HealthKeeper.savesWorkouts(defaults))
        defaults.set(false, forKey: SettingsKey.savesToHealth)
        #expect(!HealthKeeper.savesWorkouts(defaults))
    }

    /// Finished again after something was imported: the recording is in Health.
    @Test func aWorkoutWithDataFromHealthGetsNoEntryOfItsOwn() async {
        let session = workout()
        session.healthImport = HealthImport(createdWorkout: false, entries: [])
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        #expect(shelf.held.isEmpty)
    }

    @Test func aWorkoutOnlyLoggedStaysOut() async {
        keeper.finished(workout(minutes: nil), at: start + 3600)
        await keeper.settled()
        #expect(shelf.held.isEmpty)
    }

    // MARK: - With the watch

    @Test func whatTheWatchSavedIsLeftAloneWhicheverCameFirst() async {
        let session = workout()
        watchSaves(session)
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        #expect(shelf.writes == 0)

        let other = workout()
        keeper.finished(other, at: start + 3600)
        await keeper.settled()
        #expect(shelf.writes == 1)
        watchSaves(other)
        await keeper.settled()
        #expect(shelf.held[other.id]?.isMeasured == true)
        #expect(shelf.writes == 1)
    }

    @Test func measuredOnlyFromTheMiddleOnItStillCountsWhole() async {
        let session = workout()
        watchSaves(session, from: 900)
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        #expect(shelf.held[session.id]?.entry.start == start)
        #expect(shelf.held[session.id]?.isMeasured == true)
        #expect(shelf.held[session.id]?.version == 1_000_001)
    }

    /// Finished, taken up again and finished: one entry, with the gap as a
    /// pause, though the watch saved only the second part.
    @Test func aResumedWorkoutStaysOneEntry() async {
        let session = workout(minutes: 20)
        watchSaves(session, to: 1200)
        keeper.finished(session, at: start + 1200)
        await keeper.settled()

        session.durationSeconds = 3000
        let gap = DateInterval(start: start + 1200, end: start + 1800)
        keeper.finished(session, at: start + 3600, pauses: [gap])
        await keeper.settled()
        watchSaves(session, from: 1800, to: 3600, version: 2_000_000)
        await keeper.settled()

        #expect(shelf.held.count == 1)
        #expect(shelf.held[session.id]?.entry == HealthEntry(kind: .strength, start: start, end: start + 3600, pauses: [gap]))
        #expect(shelf.held[session.id]?.isMeasured == true)
    }

    // MARK: - Changing and removing

    @Test func aMovedWorkoutMovesItsEntry() async {
        let session = workout()
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        session.date = start - 86_400
        keeper.follow([session])
        await keeper.settled()
        #expect(shelf.held[session.id]?.entry == HealthEntry(kind: .strength, start: start - 86_400, end: start - 86_400 + 3600))
    }

    /// Long after the finish nothing is remembered of it here: what Health
    /// holds is what is changed.
    @Test func anOldEntryFollowsTooAndNoneIsMade() async {
        let old = workout(), without = workout()
        watchSaves(old)
        old.date = start - 3600
        keeper.follow([old, without])
        await keeper.settled()
        #expect(shelf.held[old.id]?.entry.start == start - 3600)
        #expect(shelf.held[without.id] == nil)
    }

    @Test func withTheSwitchOffWhatIsThereStillFollows() async {
        let session = workout()
        watchSaves(session)
        defaults.set(false, forKey: SettingsKey.savesToHealth)
        session.date = start - 3600
        keeper.follow([session])
        await keeper.settled()
        #expect(shelf.held[session.id]?.entry.start == start - 3600)
    }

    @Test func removedItStaysOutThoughTheWatchIsLate() async {
        let session = workout()
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        keeper.remove([session.id])
        await keeper.settled()
        #expect(shelf.held.isEmpty)
        watchSaves(session)
        await keeper.settled()
        #expect(shelf.held.isEmpty)

        keeper.add(session)
        await keeper.settled()
        #expect(await keeper.inHealth([session.id]) == [session.id])
    }

    @Test func takenOutInTheHealthAppItDoesNotComeBack() async {
        let session = workout()
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        shelf.held = [:]
        keeper.refresh()
        session.date = start - 3600
        keeper.follow([session])
        await keeper.settled()
        #expect(shelf.held.isEmpty)
    }

    // MARK: - When it does not work at once

    @Test func aLockedIPhoneCatchesUpAfterALaunch() async {
        shelf.isLocked = true
        let session = workout()
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        #expect(shelf.held.isEmpty)

        shelf.isLocked = false
        let relaunched = HealthKeeper(shelf: shelf, defaults: defaults)
        relaunched.start()
        await relaunched.settled()
        #expect(shelf.held[session.id] != nil)
    }

    @Test func whereHealthRefusesNothingIsSavedOrClaimed() async {
        shelf.isOpen = false
        let session = workout()
        keeper.finished(session, at: start + 3600)
        await keeper.settled()
        #expect(shelf.writes == 0)
        #expect(await keeper.inHealth([session.id]).isEmpty)
    }

    /// Health may hold an entry a little differently than it was given: it
    /// must not be written over and over.
    @Test func whatWasWrittenIsNotWrittenAgain() {
        var ledger = HealthLedger()
        let id = UUID()
        let wanted = HealthEntry(kind: .strength, start: start, end: start + 3600)
        ledger.want(wanted, of: id, creates: true, isMeasured: false, at: .now)
        #expect(ledger.steps(found: [:]) == [.save(wanted, of: id, version: 1, isMeasured: false)])
        ledger.wrote(wanted, of: id, version: 1)
        let odd = StoredHealthEntry(workoutID: id, entry: HealthEntry(kind: .strength, start: start, end: start + 60), version: 1, isMeasured: false)
        #expect(ledger.steps(found: [id: odd]).isEmpty)
    }

    /// Changed while the entry was being saved: what was saved is not the
    /// last word.
    @Test func aChangeDuringTheSaveIsStillDone() {
        var ledger = HealthLedger()
        let id = UUID()
        let wanted = HealthEntry(kind: .strength, start: start, end: start + 3600)
        ledger.want(wanted, of: id, creates: true, isMeasured: false, at: .now)
        ledger.wantGone(id, at: .now)
        ledger.wrote(wanted, of: id, version: 1)
        let saved = StoredHealthEntry(workoutID: id, entry: wanted, version: 1, isMeasured: false)
        #expect(ledger.steps(found: [id: saved]) == [.remove(id)])
    }
}
