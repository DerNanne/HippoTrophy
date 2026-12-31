import UserNotifications

/// The signals of an interval training as notifications, for a screen that is
/// off: the app sleeps through the changes, and the system gives them for it.
/// All of them are handed over at once, as nobody wakes the app in between.
@MainActor
final class IntervalSignalSchedule {
    /// The system keeps 64 waiting, and a few are for other things. A training
    /// with more changes gets the rest once the app has been awake again.
    static let limit = 60
    private nonisolated static let idPrefix = "interval-signal-"
    private static let allIDs = (0..<limit).map { "\(idPrefix)\($0)" }
    /// One this close is given right now, and is not taken back any more.
    private static let dueWithin: TimeInterval = 0.5

    /// What waits, by the place of its id. Empty after a launch, when nobody
    /// knows what the run of the app before left waiting.
    private var waiting: [Int: IntervalSignal] = [:]
    private var knowsWhatWaits = false
    private let sound: (IntervalSignal.Sound) -> UNNotificationSound

    init(sound: @escaping (IntervalSignal.Sound) -> UNNotificationSound) {
        self.sound = sound
    }

    nonisolated static func owns(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    /// Nothing is known to wait any more, as after a launch: the next `set`
    /// hands all of them over.
    func forget() {
        waiting = [:]
        knowsWhatWaits = false
    }

    /// Makes `signals` the ones that wait; none for a training that is over or
    /// stands still.
    func set(_ signals: [IntervalSignal], at now: Date) {
        let center = UNUserNotificationCenter.current()
        let due = waiting.filter { abs($0.value.at.timeIntervalSince(now)) <= Self.dueWithin }
        // A signal keeps its place, so that most of them are left alone.
        let kept = waiting.filter { due[$0.key] == nil && $0.value.at > now && signals.contains($0.value) }
        let new = signals.filter { !kept.values.contains($0) && !due.values.contains($0) && $0.at > now }
        let free = (0..<Self.limit).filter { due[$0] == nil && kept[$0] == nil }

        let dropped = knowsWhatWaits ? waiting.keys.filter { due[$0] == nil && kept[$0] == nil } : free
        if !dropped.isEmpty {
            let ids = dropped.map { Self.allIDs[$0] }
            center.removePendingNotificationRequests(withIdentifiers: ids)
            // What was said about the phases before is over, wherever it is read.
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
        knowsWhatWaits = true

        waiting = kept.merging(due) { kept, _ in kept }
        for (place, signal) in zip(free, new) {
            waiting[place] = signal
            let content = UNMutableNotificationContent()
            content.title = signal.title
            content.body = signal.body
            content.sound = sound(signal.sound)
            content.threadIdentifier = "intervals"
            center.add(UNNotificationRequest(
                identifier: Self.allIDs[place], content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(0.1, signal.at.timeIntervalSince(now)), repeats: false)
            ))
        }
    }
}
