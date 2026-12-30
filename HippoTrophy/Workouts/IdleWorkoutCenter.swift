import Foundation
import Observation
import SwiftData
import UserNotifications

/// Looks after a workout someone forgot to finish: asks after an hour without
/// a change, in the app or as a notification, and ends it after two, with its
/// last set. `WorkoutIdle` decides; this carries it out.
///
/// An app put away cannot act at the second hour. It catches up when it is
/// opened next, and since the end is the last set's time, nothing is lost by
/// coming late.
@MainActor
@Observable
final class IdleWorkoutCenter {
    static let shared = IdleWorkoutCenter()

    /// Whether the app asks if the workout goes on.
    private(set) var isAsking = false

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let running: RunningWorkoutCenter

    nonisolated static let notificationID = "idle-workout"
    nonisolated static let categoryID = "idle-workout"
    nonisolated static let goOnAction = "go-on"
    nonisolated static let finishAction = "finish"

    /// How long the watch is given to hand over what it did while out of
    /// reach, before a workout is taken for forgotten on opening the app.
    private static let settling: Duration = .seconds(4)
    /// What a person training changes. Not the workouts and exercises
    /// themselves: the app touches those on its own, at launch.
    nonisolated private static let trainedEntities: Set<String> = ["SetEntry", "FieldValue"]

    init(running: RunningWorkoutCenter? = nil) {
        self.running = running ?? .shared
    }

    func start(with container: ModelContainer) {
        self.container = container
        SetClockCenter.shared.start(with: container)
        running.onChange = { [weak self] in self?.refresh() }
        NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            let changed = Self.changesTraining(note.userInfo)
            MainActor.assumeIsolated {
                if changed { self?.running.touch() }
            }
        }
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [
                UNNotificationAction(identifier: Self.goOnAction, title: "Still Training"),
                UNNotificationAction(identifier: Self.finishAction, title: "Finish Workout"),
            ],
            intentIdentifiers: []
        ), SetClockCenter.notificationCategory])
        refresh()
    }

    nonisolated private static func changesTraining(_ info: [AnyHashable: Any]?) -> Bool {
        [ModelContext.NotificationKey.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers].contains { key in
            let ids = info?[key.rawValue] as? [PersistentIdentifier] ?? []
            return ids.contains { trainedEntities.contains($0.entityName) }
        }
    }

    /// The app was opened. A workout that looks forgotten may have gone on on
    /// the watch, whose word arrives in the next seconds.
    func appBecameActive() {
        // An interval training went on while the app slept.
        if SetClockCenter.shared.clock != nil { refresh() }
        guard let idleSince = idleSince, WorkoutIdle.verdict(idleSince: idleSince, at: .now) != .active else { return }
        Task {
            try? await Task.sleep(for: Self.settling)
            refresh()
        }
    }

    /// Since when nothing changed; nil with no workout that can be forgotten.
    /// One whose date was moved is being logged, not trained.
    private var idleSince: Date? {
        guard let running = running.running, running.startedAt != nil else { return nil }
        return running.lastActivityAt
    }

    func refresh(at now: Date = .now) {
        task?.cancel()
        SetClockCenter.shared.refresh(at: now)
        // While a clock runs, the question is whether that goes on. One that
        // stands still says nothing, and an hour is an hour again.
        if let clock = SetClockCenter.shared.clock, !clock.timing.isPaused {
            isAsking = false
            removeNotification()
            return
        }
        guard let idleSince else {
            isAsking = false
            removeNotification()
            // Carried over from a build that did not keep it: counted from here.
            if running.running?.startedAt != nil, running.running?.lastActivityAt == nil { running.touch(at: now) }
            return
        }
        switch WorkoutIdle.verdict(idleSince: idleSince, at: now) {
        case .active:
            isAsking = false
        case .ask:
            isAsking = true
        case .end:
            isAsking = false
            removeNotification()
            end(idleSince: idleSince, orAt: nil)
            return
        }
        // The device the last change was made on asks; the iPhone's
        // notification would reach the wrist besides.
        if running.running?.lastActivityOnWatch == true {
            removeNotification()
        } else {
            scheduleNotification(at: idleSince.addingTimeInterval(WorkoutIdle.asksAfter), now: now)
        }
        guard let next = WorkoutIdle.nextChange(idleSince: idleSince, after: now) else { return }
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    // MARK: - The answers

    func goOn() {
        isAsking = false
        running.touch()
    }

    /// Finish, said to the question: with the last set, or now if none is
    /// done. Sets not done stay as planned.
    func finish() {
        isAsking = false
        guard let idleSince else { return }
        end(idleSince: idleSince, orAt: .now)
    }

    /// The clock of a set was given up, two hours after it asked: the workout
    /// is as forgotten as one without a change for as long.
    func endForgotten() {
        guard let idleSince else { return }
        isAsking = false
        removeNotification()
        end(idleSince: idleSince, orAt: nil)
    }

    /// Ends the workout with its last set, or with `fallback` where nothing is
    /// done. Without one it stays open: there is nothing to finish, and
    /// nothing is ever deleted by itself.
    private func end(idleSince: Date, orAt fallback: Date?) {
        guard let container, let training = running.running else { return }
        let context = container.mainContext
        let id = training.sessionID
        guard let session = try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first else { return }
        // A clock left standing still: the set is what was trained until then.
        session.clockedSets.forEach { $0.clocked.giveUp(at: .now) }
        guard let endedAt = TrainingEnd.end(of: session, idleSince: idleSince, countsEntered: training.countsEnteredSets(defaults: .standard)) ?? fallback
        else { return }
        TrainingEnd.finishForgotten(session, at: endedAt, automatically: fallback == nil, running: running, in: context)
        try? context.save()
    }

    // MARK: - Notification

    private func removeNotification() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
    }

    /// Set anew with every change. Without the permission the rest timer asks
    /// for, nothing comes, and the app asks when it is opened.
    private func scheduleNotification(at date: Date, now: Date) {
        guard date > now else { return }
        let content = UNMutableNotificationContent()
        content.title = "Still Training?"
        content.body = "Nothing has changed in your workout for an hour. Without an answer it ends with your last set."
        content.sound = .default
        content.categoryIdentifier = Self.categoryID
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSince(now)), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger))
    }
}
