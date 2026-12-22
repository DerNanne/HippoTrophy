import Foundation
import Observation
import SwiftData

/// Keeps one entry in Apple Health for a workout, and keeps it right: saved
/// at Finish, replaced when the workout's time or kind changed, gone when the
/// user says so. `HealthLedger` decides what is to be done.
///
/// The watch saves what it measured itself, under the same identifier, so
/// the two never stand side by side.
@MainActor
@Observable
final class HealthKeeper {
    static let shared = HealthKeeper(shelf: AppleHealthShelf(), defaults: .standard)

    /// Counts up when entries came or went: whoever shows one looks again.
    private(set) var revision = 0

    @ObservationIgnored private let shelf: HealthShelf
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var ledger: HealthLedger {
        didSet {
            guard ledger != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(ledger), forKey: Self.ledgerKey)
        }
    }
    /// Off until the app starts it, so unit tests leave Health alone.
    @ObservationIgnored private(set) var isOn = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isDue = false

    /// State, not a setting: no business of a backup.
    static let ledgerKey = "healthLedger"

    init(shelf: HealthShelf, defaults: UserDefaults) {
        self.shelf = shelf
        self.defaults = defaults
        ledger = defaults.data(forKey: Self.ledgerKey)
            .flatMap { try? JSONDecoder().decode(HealthLedger.self, from: $0) } ?? HealthLedger()
    }

    func start() {
        isOn = true
        refresh()
    }

    /// Whether finished workouts go to Health. Until the user says, they do
    /// where the watch measures: the question there says so.
    static func savesWorkouts(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: SettingsKey.savesToHealth) as? Bool ?? defaults.bool(forKey: SettingsKey.measuresHeartRate)
    }

    // MARK: - What happens to workouts

    /// A workout was finished at `end`, with `pauses` where it was taken up
    /// again. Nothing for one logged rather than trained, and none of its own
    /// for one with data from Health: what went on is there already.
    func finished(_ session: WorkoutSession, at end: Date, pauses: [DateInterval] = []) {
        guard isOn, session.durationSeconds != nil else { return }
        let entry = HealthEntry(kind: session.kind(), start: session.date, end: end, pauses: pauses)
        ledger.want(entry, of: session.id, creates: session.healthImport == nil && Self.savesWorkouts(defaults), isMeasured: session.heartRate != nil, at: .now)
        refresh()
    }

    /// Workouts were changed, here or in the web app.
    func follow(_ sessions: [WorkoutSession]) {
        guard isOn, let context = sessions.first?.modelContext else { return }
        // Read once and written once, however many there are.
        let categories = ((try? context.fetch(FetchDescriptor<ExerciseDefinition>())) ?? []).categoriesByID
        var ledger = ledger
        defer { refresh() }
        defer { self.ledger = ledger }
        for session in sessions {
            ledger.follow(
                session.id, kind: session.kind(categories: categories), date: session.date, seconds: session.durationSeconds.map(TimeInterval.init),
                isMeasured: session.heartRate != nil, at: .now
            )
        }
    }

    /// What the watch measured in a workout arrived.
    func measured(_ id: UUID) {
        guard isOn else { return }
        ledger.measured(id)
        refresh()
    }

    /// Saves an entry for a workout finished earlier, as long as it took.
    func add(_ session: WorkoutSession) {
        guard isOn, session.healthImport == nil, let seconds = session.durationSeconds else { return }
        let entry = HealthEntry(kind: session.kind(), start: session.date, end: session.date.addingTimeInterval(TimeInterval(seconds)))
        ledger.want(entry, of: session.id, creates: true, isMeasured: session.heartRate != nil, at: .now)
        refresh()
    }

    func remove(_ ids: Set<UUID>) {
        guard isOn, !ids.isEmpty else { return }
        ids.forEach { ledger.wantGone($0, at: .now) }
        refresh()
    }

    /// The workouts are deleted and their entries stay.
    func forget(_ ids: Set<UUID>) {
        ids.forEach { ledger.forget($0) }
    }

    /// Which of these workouts have an entry. None where nobody may look, or
    /// can.
    func inHealth(_ ids: Set<UUID>) async -> Set<UUID> {
        await lookUp(ids) ?? []
    }

    /// The same; nil where nobody can look right now: while the iPhone is
    /// locked, or before the app has started this.
    func lookUp(_ ids: Set<UUID>) async -> Set<UUID>? {
        guard isOn else { return nil }
        guard shelf.isOpen, !ids.isEmpty else { return [] }
        guard let found = try? await shelf.entries(of: ids) else { return nil }
        return Set(found.map(\.workoutID)).filter { ledger.holds($0, found: true) }
    }

    // MARK: - Carrying out

    /// Compares what Health holds with what it should, and puts it right. One
    /// run at a time; what comes up meanwhile is for the next. What fails is
    /// left for the next occasion: the app coming back, or Health changing.
    func refresh() {
        guard isOn, shelf.isOpen else { return }
        shelf.watch { [weak self] in self?.healthChanged() }
        isDue = true
        guard task == nil else { return }
        task = Task {
            while isDue {
                isDue = false
                await run()
            }
            task = nil
        }
    }

    private func healthChanged() {
        revision += 1
        refresh()
    }

    private func run() async {
        ledger.forgetOld(at: .now)
        guard shelf.isOpen, !ledger.wishes.isEmpty, let found = try? await shelf.entries(of: Set(ledger.wishes.keys)) else { return }
        let newest = Dictionary(found.map { ($0.workoutID, $0) }, uniquingKeysWith: { $0.version > $1.version ? $0 : $1 })
        let steps = ledger.steps(found: newest)
        guard !steps.isEmpty else { return }
        for step in steps {
            switch step {
            case .save(let entry, let id, let version, let isMeasured):
                guard (try? await shelf.save(entry, of: id, version: version, isMeasured: isMeasured)) != nil else { continue }
                ledger.wrote(entry, of: id, version: version)
            case .remove(let id):
                try? await shelf.remove([id])
            }
        }
        revision += 1
    }

    /// Waits for what is under way; for tests.
    func settled() async {
        await task?.value
    }
}

extension WorkoutSession {
    /// What kind of training it was: by the exercises with something logged,
    /// or by all of them where nothing is yet.
    func kind() -> WorkoutKind {
        kind(categories: modelContext.flatMap { try? $0.fetch(FetchDescriptor<ExerciseDefinition>()) }?.categoriesByID ?? [:])
    }

    /// The same for many workouts, with the exercises fetched once.
    func kind(categories: [UUID: ExerciseCategory?]) -> WorkoutKind {
        let logged = exercises.filter(\.hasLoggedData)
        return WorkoutKind(of: (logged.isEmpty ? exercises : logged).map { entry in
            WorkoutKind.Exercise(category: categories[entry.definitionID]??.rawValue, catalogKey: entry.catalogKey)
        })
    }
}

extension [ExerciseDefinition] {
    var categoriesByID: [UUID: ExerciseCategory?] {
        Dictionary(map { ($0.id, $0.category) }, uniquingKeysWith: { first, _ in first })
    }
}
