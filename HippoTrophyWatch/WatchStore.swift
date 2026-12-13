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

    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var restTask: Task<Void, Never>?

    private static let fileURL = URL.applicationSupportDirectory.appending(path: "watch-log.json")
    private static let notificationID = "rest-timer"
    /// How long a turn of the crown is left to settle before the iPhone hears
    /// of it.
    private static let settling: Duration = .seconds(2)

    private override init() {
        super.init()
        if let data = try? Data(contentsOf: Self.fileURL),
           let saved = try? JSONDecoder().decode(WatchLog.self, from: data) {
            log = saved
        }
    }

    func activate() {
        UNUserNotificationCenter.current().delegate = self
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        waitForTheEndOfRest()
    }

    /// Changes the log, then keeps it and sends it: at once when the change
    /// was a decision, a moment later when more of the same will follow.
    func update(settling: Bool = false, _ change: (inout WatchLog) -> Void) {
        let rest = log.rest
        change(&log)
        persist()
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

    private func persist() {
        guard let data = try? JSONEncoder().encode(log) else { return }
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.fileURL, options: .atomic)
    }

    private func receive(_ context: [String: Any]) {
        guard let data = context[WatchWire.contextKey] as? Data,
              let decoded = try? WatchWire.decode(WatchContext.self, from: data)
        else { return }
        let rest = log.rest
        log.receive(decoded)
        persist()
        if log.rest != rest { restChanged() }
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
        persist()
        waitForTheEndOfRest()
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
