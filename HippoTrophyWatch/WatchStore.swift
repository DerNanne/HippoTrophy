import Foundation
import Observation
import UserNotifications
import WatchConnectivity
import WatchKit

/// Carries out what `WatchLog` decides: keeps it on disk, so a watch that went
/// back to its face or was restarted goes on where it was, sends what the
/// iPhone has not heard, and buzzes when a rest ends.
@MainActor
@Observable
final class WatchStore: NSObject {
    static let shared = WatchStore()

    private(set) var log = WatchLog()
    let meter = HeartRateMeter()
    /// Opened by the iPhone to measure, before its workout is here: until
    /// then the session runs on this word alone.
    @ObservationIgnored private var expectsWorkoutUntil: Date?
    /// Another app took the sensor over; left to it until the next workout.
    @ObservationIgnored private var leavesMeasuringTo: UUID?

    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var restTask: Task<Void, Never>?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    /// Whether the watch asks if the workout goes on.
    private(set) var isAskingWhetherItGoesOn = false

    private static let fileURL = URL.applicationSupportDirectory.appending(path: "watch-log.json")
    private static let notificationID = "rest-timer"
    private static let idleNotificationID = "idle-workout"
    /// How long a turn of the crown is left to settle before the iPhone hears
    /// of it.
    private static let settling: Duration = .seconds(2)

    private override init() {
        super.init()
        if let data = try? Data(contentsOf: Self.fileURL),
           let saved = try? JSONDecoder().decode(WatchLog.self, from: data) {
            log = saved
        }
        meter.onReading = { [weak self] beats, date in self?.heard(beats, at: date) }
    }

    func activate() {
        UNUserNotificationCenter.current().delegate = self
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        waitForTheEndOfRest()
        checkIdle()
        Task {
            await meter.recover()
            checkMeasuring()
        }
    }

    /// Changes the log, then keeps it and sends it: at once when the change
    /// was a decision, a moment later when more of the same will follow.
    func update(settling: Bool = false, _ change: (inout WatchLog) -> Void) {
        let rest = log.rest
        let before = log.workout
        change(&log)
        if log.workout != nil, log.workout != before { log.touch(at: .now) }
        persist()
        checkIdle()
        checkMeasuring()
        if log.rest != rest { restChanged() }
        send(after: settling ? Self.settling : .zero)
    }

    /// Whatever the iPhone says next is what the workout is.
    func refresh() {
        guard WCSession.default.activationState == .activated else { return }
        receive(WCSession.default.receivedApplicationContext)
        if WCSession.default.isReachable, log.pending.isEmpty {
            message([WatchWire.requestKey: true], onFailure: {})
        }
        send(after: .zero)
    }

    @ObservationIgnored private var lastKept = Date.distantPast

    private func persist() {
        lastKept = .now
        guard let data = try? JSONEncoder().encode(log) else { return }
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.fileURL, options: .atomic)
    }

    private func receive(_ context: [String: Any]) {
        #if DEBUG
        // What an iPhone said earlier would write over the demo.
        guard UserDefaults.standard.string(forKey: "watchDemo") == nil else { return }
        #endif
        guard let data = context[WatchWire.contextKey] as? Data,
              let decoded = try? WatchWire.decode(WatchContext.self, from: data)
        else { return }
        let rest = log.rest
        let owed = log.pending.count
        log.receive(decoded)
        persist()
        checkIdle()
        checkMeasuring()
        if log.rest != rest { restChanged() }
        // The workout ended over there: what was measured in it is owed.
        if log.pending.count > owed { send(after: .zero) }
    }

    // MARK: - Sending

    private func send(after delay: Duration) {
        sendTask?.cancel()
        sendTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            sendPending()
        }
    }

    /// All that is pending, each time: with the iPhone at hand as a message,
    /// which wakes the app, or else queued for when it is back. A queued
    /// lot is out of date once there is a newer one.
    private func sendPending() {
        let session = WCSession.default
        guard session.activationState == .activated, !log.pending.isEmpty,
              let data = try? WatchWire.encode(log.pending)
        else { return }
        let payload = [WatchWire.operationsKey: data]
        if session.isReachable {
            message(payload) { [weak self] in self?.queue(payload) }
        } else {
            queue(payload)
        }
    }

    /// The answer is the iPhone's word on everything, as in its context.
    private func message(_ payload: [String: Any], onFailure: @escaping () -> Void) {
        WCSession.default.sendMessage(payload, replyHandler: { reply in
            guard let data = reply[WatchWire.contextKey] as? Data else { return }
            Task { @MainActor in WatchStore.shared.receive([WatchWire.contextKey: data]) }
        }, errorHandler: { _ in
            Task { @MainActor in onFailure() }
        })
    }

    private func queue(_ payload: [String: Any]) {
        let session = WCSession.default
        session.outstandingUserInfoTransfers.forEach { $0.cancel() }
        session.transferUserInfo(payload)
    }

    // MARK: - Heart rate

    /// Starts or ends measuring as the log says. Every change comes through
    /// here, so it makes no difference who made it, or where.
    private func checkMeasuring(at now: Date = .now) {
        if let workout = log.workout {
            expectsWorkoutUntil = nil
            guard leavesMeasuringTo != workout.id else { return }
            if log.measures(at: now) {
                meter.start(isCardio: workout.isCardio)
            } else {
                // Not asked for any more, or nothing done for hours: no
                // workout to keep.
                meter.end(at: nil, savesToHealth: false)
            }
        } else if expectsWorkoutUntil.map({ now < $0 }) != true {
            meter.end(at: log.lastEnding?.endedAt, savesToHealth: log.savesToHealth ?? true)
        }
    }

    /// The iPhone started a workout and opened the app to measure it. The
    /// workout itself is on its way.
    func expectWorkout(isCardio: Bool) {
        refresh()
        guard log.workout == nil else { return checkMeasuring() }
        expectsWorkoutUntil = .now.addingTimeInterval(60)
        meter.start(isCardio: isCardio)
        Task {
            try? await Task.sleep(for: .seconds(61))
            guard log.workout == nil else { return }
            expectsWorkoutUntil = nil
            meter.end(at: nil, savesToHealth: false)
        }
    }

    func measurementWasTaken() {
        leavesMeasuringTo = log.workout?.id
    }

    /// Kept on disk about once a minute rather than with every reading; a
    /// tick in between keeps it too.
    private func heard(_ beats: Double, at date: Date) {
        log.heard(beats, at: date)
        guard Date.now.timeIntervalSince(lastKept) > 60 else { return }
        persist()
    }

    /// The answer to the question at the first workout.
    func answerAboutHeartRate(_ measures: Bool) {
        update { $0.answerAboutHeartRate(measures) }
    }

    // MARK: - Forgotten workouts

    /// Asks after an hour without a change, ends the workout after two. The
    /// notification is for a watch whose app sleeps, and only from here if
    /// the last change was made here: the iPhone's own reaches the wrist too.
    func checkIdle(at now: Date = .now) {
        idleTask?.cancel()
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.idleNotificationID])
        let verdict = log.idleVerdict(at: now)
        if verdict == .ask, !isAskingWhetherItGoesOn { WKInterfaceDevice.current().play(.notification) }
        isAskingWhetherItGoesOn = verdict == .ask
        guard log.workout?.startedAt != nil, let idleSince = log.lastActivityAt else { return }
        if verdict == .end {
            log.finishIdle()
            persist()
            checkMeasuring()
            send(after: .zero)
            return
        }
        if verdict == .active, log.lastActivityHere == true {
            let content = UNMutableNotificationContent()
            content.title = "Still Training?"
            content.body = "Nothing has changed in your workout for an hour."
            content.sound = .default
            center.add(UNNotificationRequest(
                identifier: Self.idleNotificationID,
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, idleSince.addingTimeInterval(WorkoutIdle.asksAfter).timeIntervalSince(now)), repeats: false)
            ))
        }
        guard let next = WorkoutIdle.nextChange(idleSince: idleSince, after: now) else { return }
        idleTask = Task {
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)))
            guard !Task.isCancelled else { return }
            checkIdle()
        }
    }

    func goOn() {
        update { $0.goOn(at: .now) }
    }

    // MARK: - Rest

    /// Before training starts, rather than in the way of the first rest.
    func askForNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// A notification for a wrist down, with the watch back on its face; the
    /// buzz for when the app is open, which `waitForTheEndOfRest` does.
    private func restChanged() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        waitForTheEndOfRest()
        guard let rest = log.rest else { return }
        let content = UNMutableNotificationContent()
        content.title = rest.kind == .betweenSides ? "Other Side" : "Rest Over"
        content.body = rest.exerciseName
        content.sound = .default
        let seconds = max(1, rest.remaining(at: .now))
        let request = UNNotificationRequest(
            identifier: Self.notificationID,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        )
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.add(request)
        }
    }

    private func waitForTheEndOfRest() {
        restTask?.cancel()
        guard let rest = log.rest else { return }
        restTask = Task {
            try? await Task.sleep(for: .seconds(rest.remaining(at: .now)))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.stop)
            log.endRest()
            persist()
        }
    }

    #if DEBUG
    /// A log to look at without an iPhone: `-watchDemo` with `set`, `rest`,
    /// `list` or `templates`.
    func loadDemo(_ state: String) {
        log = .demo(state)
        if state.hasPrefix("pulse") { meter.showDemo(118) }
        persist()
        waitForTheEndOfRest()
        checkMeasuring()
    }
    #endif
}

extension WatchStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in refresh() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in refresh() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[WatchWire.contextKey] as? Data else { return }
        Task { @MainActor in receive([WatchWire.contextKey: data]) }
    }
}

extension WatchStore: UNUserNotificationCenterDelegate {
    /// With the app open the screen shows the end of the rest; the buzz is all
    /// that is needed, and `waitForTheEndOfRest` gives it.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        []
    }
}
