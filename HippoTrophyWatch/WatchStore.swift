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
    @ObservationIgnored private var heartRateDemand = LiveHeartRateDemand()
    @ObservationIgnored private var lastReading: LiveHeartRate?
    /// Another app took the sensor over; left to it until the next workout.
    @ObservationIgnored private var leavesMeasuringTo: UUID?

    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var restTask: Task<Void, Never>?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private let signals = IntervalSignalSchedule { _ in .default }
    /// Whether the watch asks if the clock of a set still goes on.
    private(set) var isAskingAboutClock = false
    /// Whether the watch asks if the workout goes on.
    private(set) var isAskingWhetherItGoesOn = false

    private static let fileURL = URL.applicationSupportDirectory.appending(path: "watch-log.json")
    private static let notificationID = "rest-timer"
    private static let idleNotificationID = "idle-workout"
    private static let plannedNotificationID = "set-clock-planned"
    private static let questionNotificationID = "set-clock-question"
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
        meter.onEnergy = { [weak self] active, resting, date in self?.log.burned(active: active, resting: resting, at: date) }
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

    /// The watch app is updated apart from the iPhone's, so the iPhone shows
    /// which one this is. The context waits until it can be handed over.
    private func tellBuild() {
        guard WCSession.default.activationState == .activated, let build = try? WatchWire.encode(AppBuild.current) else { return }
        try? WCSession.default.updateApplicationContext([WatchWire.buildKey: build])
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

    private func receive(_ context: [String: Any], isAnswer: Bool = false) {
        #if DEBUG
        // What an iPhone said earlier would write over the demo.
        guard UserDefaults.standard.string(forKey: "watchDemo") == nil else { return }
        #endif
        guard let data = context[WatchWire.contextKey] as? Data,
              let decoded = try? WatchWire.decode(WatchContext.self, from: data)
        else { return }
        let rest = log.rest
        let owed = log.pending.last?.seq
        log.receive(decoded, isAnswer: isAnswer)
        persist()
        checkIdle()
        checkMeasuring()
        if log.rest != rest { restChanged() }
        // The workout ended over there, or a timed set: what was measured in
        // it is owed.
        if let last = log.pending.last?.seq, last != owed { send(after: .zero) }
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
            Task { @MainActor in WatchStore.shared.receive([WatchWire.contextKey: data], isAnswer: true) }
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
                meter.start(workout.kind)
            } else {
                // Not asked for any more, or nothing done for hours: no
                // workout to keep.
                meter.end(nil, savesToHealth: false)
            }
        } else if expectsWorkoutUntil.map({ now < $0 }) != true {
            meter.end(log.lastEnding, savesToHealth: log.keepsInHealth)
        }
    }

    /// The iPhone started a workout and opened the app to measure it. The
    /// workout itself is on its way.
    func expectWorkout(_ kind: WorkoutKind) {
        refresh()
        guard log.workout == nil else { return checkMeasuring() }
        expectsWorkoutUntil = .now.addingTimeInterval(60)
        meter.start(kind)
        Task {
            try? await Task.sleep(for: .seconds(61))
            guard log.workout == nil else { return }
            expectsWorkoutUntil = nil
            meter.end(nil, savesToHealth: false)
        }
    }

    func measurementWasTaken() {
        leavesMeasuringTo = log.workout?.id
    }

    /// Kept on disk about once a minute rather than with every reading; a
    /// tick in between keeps it too.
    private func heard(_ beats: Double, at date: Date) {
        log.heard(beats, at: date)
        let reading = LiveHeartRate(beatsPerMinute: Int(beats.rounded()), at: date)
        lastReading = reading
        show(reading)
        guard Date.now.timeIntervalSince(lastKept) > 60 else { return }
        persist()
    }

    /// To an iPhone with the workout on its screen.
    private func show(_ reading: LiveHeartRate, at now: Date = .now) {
        guard heartRateDemand.isOpen(at: now), WCSession.default.isReachable, let data = try? WatchWire.encode(reading) else { return }
        WCSession.default.sendMessage([WatchWire.heartRateKey: data], replyHandler: nil)
    }

    private func iPhoneShowsHeartRate(_ isShown: Bool) {
        guard isShown else { return heartRateDemand.ended() }
        let wasOpen = heartRateDemand.isOpen(at: .now)
        heartRateDemand.asked(at: .now)
        // The next reading may be a while off.
        if !wasOpen, meter.isMeasuring, let lastReading { show(lastReading) }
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
        advanceIntervals(at: now)
        idleTask?.cancel()
        checkClock(at: now)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.idleNotificationID])
        let verdict = log.idleVerdict(at: now)
        if verdict == .ask, !isAskingWhetherItGoesOn { WKInterfaceDevice.current().play(.notification) }
        isAskingWhetherItGoesOn = verdict == .ask
        guard log.workout?.startedAt != nil, let idleSince = log.lastActivityAt else { return }
        if verdict == .end {
            log.finishIdle()
            isAskingAboutClock = false
            persist()
            checkMeasuring()
            send(after: .zero)
            return
        }
        let clockRuns = log.workout?.clockedSet?.timing?.isPaused == false
        if verdict == .active, log.lastActivityHere == true, !clockRuns {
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
        // While a clock runs, it decides when to look again.
        if let clock = log.workout?.clockedSet?.timing, !clock.isPaused { return }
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

    // MARK: - The clock of a set

    /// Buzzes when the planned time is reached and when there is something to
    /// ask, and looks again when the next of these is due. The notifications
    /// are for a watch whose app sleeps, and only from here if the last change
    /// was made here, like the one about a forgotten workout.
    private func checkClock(at now: Date) {
        clockTask?.cancel()
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.plannedNotificationID, Self.questionNotificationID])
        let asks = log.asksAboutClock(at: now)
        if asks, !isAskingAboutClock { WKInterfaceDevice.current().play(.notification) }
        if isAskingAboutClock != asks { isAskingAboutClock = asks }
        guard let workout = log.workout, let set = workout.clockedSet, let clock = set.timing else { return signals.set([], at: now) }

        let name = workout.exercise(of: set)?.name ?? ""
        let intervals = workout.intervals(at: now)
        signals.set(log.lastActivityHere == true ? intervals.map { IntervalSignal.upcoming($0, exerciseName: name, at: now) } ?? [] : [], at: now)
        if log.lastActivityHere == true {
            if intervals == nil, let planned = clock.plannedSeconds, let at = clock.plannedEnd, at > now {
                notify(Self.plannedNotificationID, "\(DurationFormat.text(forSeconds: planned)) Reached", "\(name) goes on until you tap Done.", at: at, now: now)
            }
            if intervals == nil || clock.plannedEnd == nil, let at = clock.asksAt, at > now {
                notify(Self.questionNotificationID, "\(name): Still Going?", "Open the app to answer.", at: at, now: now)
            }
        }

        let reached = clock.plannedEnd.flatMap { $0 > now ? $0 : nil }
        guard let next = [reached, clock.nextChange(after: now)].compactMap({ $0 }).min() else { return }
        clockTask = Task {
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)))
            guard !Task.isCancelled else { return }
            if next == reached, intervals == nil { WKInterfaceDevice.current().play(.success) }
            checkIdle()
        }
    }

    /// Goes on to the phase an interval training is in by `now`, with a tap at
    /// the change; one slept through was a notification.
    private func advanceIntervals(at now: Date) {
        guard let ended = log.advanceIntervals(to: now) else { return }
        persist()
        let running = log.workout?.intervals(at: now)
        let began = running.map { $0.countsFrom(at: now) } ?? log.lastActivityAt ?? now
        if now.timeIntervalSince(began) < 2 {
            switch IntervalSignal.sound(from: ended, to: running?.phase) {
            case .harder: WKInterfaceDevice.current().play(.start)
            case .easier: WKInterfaceDevice.current().play(.stop)
            case .finished: WKInterfaceDevice.current().play(.success)
            }
        }
        if log.pending.isEmpty {
            // The iPhone may sleep through the change, and its lock screen with
            // it. A question wakes it.
            if WCSession.default.activationState == .activated, WCSession.default.isReachable {
                message([WatchWire.requestKey: true], onFailure: {})
            }
        } else {
            send(after: .zero)
        }
    }

    private func notify(_ id: String, _ title: String, _ body: String, at date: Date, now: Date) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: id, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSince(now)), repeats: false)
        ))
    }

    // MARK: - Rest

    /// Before training starts, rather than in the way of the first rest. The
    /// clock does not wait for the answer, and what it handed over before is
    /// refused, so it is handed over again.
    func askForNotifications() {
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined,
                  (try? await center.requestAuthorization(options: [.alert, .sound])) == true
            else { return }
            signals.forget()
            checkIdle()
        }
    }

    /// A notification for a wrist down, with the watch back on its face; the
    /// buzz for when the app is open, which `waitForTheEndOfRest` does.
    private func restChanged() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        waitForTheEndOfRest()
        guard let rest = log.rest else { return }
        let content = UNMutableNotificationContent()
        switch rest.kind {
        case .betweenSides:
            content.title = "Other Side"
            content.body = rest.exerciseName
        case .afterSet, .nextExercise:
            let message = RestEndMessage(for: rest)
            content.title = message.title
            content.body = message.body
        }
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
        // Past its goal it has buzzed already, and goes on counting.
        if rest.countsUp, rest.isOver(at: .now) { return }
        restTask = Task {
            try? await Task.sleep(for: .seconds(rest.remaining(at: .now)))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.stop)
            guard !rest.countsUp else { return }
            log.endRest()
            persist()
        }
    }

    #if DEBUG
    /// A log to look at without an iPhone: `-watchDemo` with `set`, `rest`,
    /// `restlong`, `restlongover`, `list` or `templates`.
    func loadDemo(_ state: String) {
        log = .demo(state)
        if state.hasPrefix("pulse") || state == "cardiorun" || state == "intervalsrun" { meter.showDemo(118) }
        persist()
        waitForTheEndOfRest()
        checkIdle()
        checkMeasuring()
    }
    #endif
}

extension WatchStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            tellBuild()
            refresh()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in refresh() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[WatchWire.contextKey] as? Data else { return }
        Task { @MainActor in receive([WatchWire.contextKey: data]) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let isShown = message[WatchWire.showsHeartRateKey] as? Bool else { return }
        Task { @MainActor in iPhoneShowsHeartRate(isShown) }
    }
}

extension WatchStore: UNUserNotificationCenterDelegate {
    /// With the app open the screen shows the end of the rest; the buzz is all
    /// that is needed, and `waitForTheEndOfRest` gives it.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        []
    }
}
