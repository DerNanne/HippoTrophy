import Foundation
import Testing
import UserNotifications
@testable import HippoTrophy

/// Where the system gets its answer about a notification. It takes it on the
/// main thread only: a tap on "Rest Over" ended build 38, which answered from
/// a thread of its own.
@MainActor
struct NotificationAnswerTests {
    private let delegate: UNUserNotificationCenterDelegate = RestTimerCenter.shared

    @Test func aTapIsAnsweredOnTheMainThread() async {
        let response = SystemNotification.response(to: "rest-timer", action: UNNotificationDefaultActionIdentifier)
        let onMain = await withCheckedContinuation { answered in
            delegate.userNotificationCenter?(.current(), didReceive: response) {
                answered.resume(returning: Thread.isMainThread)
            }
        }
        #expect(onMain)
    }

    /// An action runs the app's own code first, on the main actor. The answer
    /// comes from there as well.
    @Test func anActionIsAnsweredOnTheMainThread() async {
        let response = SystemNotification.response(to: IdleWorkoutCenter.notificationID, action: IdleWorkoutCenter.goOnAction)
        let onMain = await withCheckedContinuation { answered in
            delegate.userNotificationCenter?(.current(), didReceive: response) {
                answered.resume(returning: Thread.isMainThread)
            }
        }
        #expect(onMain)
    }

    @Test func aNotificationInTheOpenAppIsAnsweredOnTheMainThread() async {
        let notification = SystemNotification.notification("rest-timer")
        let answer = await withCheckedContinuation { answered in
            delegate.userNotificationCenter?(.current(), willPresent: notification) { options in
                answered.resume(returning: (options, Thread.isMainThread))
            }
        }
        #expect(answer.0 == [.sound])
        #expect(answer.1)
    }

    /// The app asks on screen itself, so its own question stays silent.
    @Test func theQuestionsTheAppAsksItselfStaySilent() async {
        for id in [IdleWorkoutCenter.notificationID, SetClockCenter.questionID] {
            let notification = SystemNotification.notification(id)
            let options = await withCheckedContinuation { answered in
                delegate.userNotificationCenter?(.current(), willPresent: notification) { answered.resume(returning: $0) }
            }
            #expect(options == [])
        }
    }
}

/// Notifications and the answers to them come from the system and have no
/// initializer. Both can be decoded, so a coder that hands out what they ask
/// for makes one.
enum SystemNotification {
    static func notification(_ id: String) -> UNNotification {
        UNNotification(coder: Coder(id: id, action: ""))!
    }

    static func response(to id: String, action: String) -> UNNotificationResponse {
        UNNotificationResponse(coder: Coder(id: id, action: action))!
    }

    private final class Coder: NSCoder {
        private let request: UNNotificationRequest
        private let action: String

        init(id: String, action: String) {
            request = UNNotificationRequest(identifier: id, content: UNNotificationContent(), trigger: nil)
            self.action = action
        }

        override var allowsKeyedCoding: Bool { true }

        override func decodeObject(forKey key: String) -> Any? {
            switch key {
            case "request": request
            case "date": Date()
            case "notification": UNNotification(coder: self)
            case "actionIdentifier": action
            default: nil
            }
        }

        override func decodeBool(forKey key: String) -> Bool { false }
        override func decodeInteger(forKey key: String) -> Int { 0 }
        override func decodeInt64(forKey key: String) -> Int64 { 0 }
    }
}
