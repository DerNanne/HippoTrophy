import Foundation
import HealthKit
import Observation

/// Measures during a workout: a workout session of the system's, which keeps
/// the sensor on and the app in front, and at its end the workout in Apple
/// Health. The watch runs one such session at a time; another app's ends when
/// this one starts. When to measure is `WatchLog`'s to say, through
/// `WatchStore`.
@MainActor
@Observable
final class HeartRateMeter: NSObject {
    /// The last reading, nil while there is none to show.
    private(set) var beatsPerMinute: Int?
    /// Whether a session runs, with a value or still waiting for one.
    private(set) var isMeasuring = false

    @ObservationIgnored var onReading: ((Double, Date) -> Void)?
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var isStarting = false
    @ObservationIgnored private var staleTask: Task<Void, Never>?
    /// Asked to end while it was still starting.
    @ObservationIgnored private var endWhenStarted: (date: Date?, saves: Bool)?

    /// A reading older than this says nothing about now.
    private static let staleAfter: Duration = .seconds(30)

    // MARK: - Starting

    /// Starts measuring, unless it does already or may not. Without the
    /// permission the workout goes on as it would without a meter.
    func start(isCardio: Bool) {
        guard !isStarting else {
            endWhenStarted = nil
            return
        }
        guard session == nil else { return }
        isStarting = true
        Task {
            defer { isStarting = false }
            guard await HealthAccess.request() else {
                endWhenStarted = nil
                return
            }
            do {
                let configuration = HealthAccess.configuration(isCardio: isCardio)
                let session = try HKWorkoutSession(healthStore: HealthAccess.store, configuration: configuration)
                let builder = session.associatedWorkoutBuilder()
                builder.dataSource = HKLiveWorkoutDataSource(healthStore: HealthAccess.store, workoutConfiguration: configuration)
                attach(session, builder)
                let start = Date.now
                session.startActivity(with: start)
                try await builder.beginCollection(at: start)
            } catch {
                detach()
            }
            if let ending = endWhenStarted {
                endWhenStarted = nil
                end(at: ending.date, savesToHealth: ending.saves)
            }
        }
    }

    /// Takes up a session the system kept while the app was gone.
    func recover() async {
        guard session == nil, let session = try? await HealthAccess.store.recoverActiveWorkoutSession() else { return }
        attach(session, session.associatedWorkoutBuilder())
    }

    private func attach(_ session: HKWorkoutSession, _ builder: HKLiveWorkoutBuilder) {
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        isMeasuring = true
    }

    private func detach() {
        session?.end()
        session = nil
        builder = nil
        isMeasuring = false
        beatsPerMinute = nil
        staleTask?.cancel()
    }

    // MARK: - Ending

    /// Ends the session, and keeps the workout in Health as it was until
    /// `date` — or not at all, with nil or where the user does not want it.
    func end(at date: Date?, savesToHealth: Bool) {
        guard !isStarting else {
            endWhenStarted = (date, savesToHealth)
            return
        }
        guard let session, let builder else { return }
        let start = builder.startDate ?? session.startDate
        detachViews()
        Task {
            session.stopActivity(with: .now)
            if let date, savesToHealth, let start, date > start {
                do {
                    try await builder.endCollection(at: date)
                    try await builder.finishWorkout()
                } catch {
                    builder.discardWorkout()
                }
            } else {
                builder.discardWorkout()
            }
            session.end()
        }
    }

    /// Nothing of the old session shows or counts any more, while it is still
    /// being saved.
    private func detachViews() {
        session?.delegate = nil
        builder?.delegate = nil
        session = nil
        builder = nil
        isMeasuring = false
        beatsPerMinute = nil
        staleTask?.cancel()
    }

    // MARK: - Readings

    private func read(_ beats: Double, at date: Date) {
        beatsPerMinute = Int(beats.rounded())
        onReading?(beats, date)
        staleTask?.cancel()
        staleTask = Task {
            try? await Task.sleep(for: Self.staleAfter)
            guard !Task.isCancelled else { return }
            beatsPerMinute = nil
        }
    }

    #if DEBUG
    func showDemo(_ beats: Int) {
        isMeasuring = true
        beatsPerMinute = beats
    }
    #endif
}

extension HeartRateMeter: HKWorkoutSessionDelegate {
    /// Ended from outside: another app started a workout of its own.
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended || toState == .stopped else { return }
        Task { @MainActor in
            guard workoutSession === session else { return }
            end(at: date, savesToHealth: WatchStore.shared.log.savesToHealth ?? true)
            WatchStore.shared.measurementWasTaken()
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            guard workoutSession === session else { return }
            detach()
            WatchStore.shared.measurementWasTaken()
        }
    }
}

extension HeartRateMeter: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let type = HKQuantityType(.heartRate)
        guard collectedTypes.contains(type), let statistics = workoutBuilder.statistics(for: type),
              let beats = statistics.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
        else { return }
        let date = statistics.mostRecentQuantityDateInterval()?.end ?? .now
        Task { @MainActor in
            guard workoutBuilder === builder else { return }
            read(beats, at: date)
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
