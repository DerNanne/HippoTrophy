import AudioToolbox
import UserNotifications

/// The three sounds of an interval training: up when it gets harder, down when
/// it gets easier, a chord at the end. Notifications play them on a locked
/// iPhone, the app itself while it is open, with a vibration either way. Both
/// play over music, and both follow the ring switch.
enum IntervalSounds {
    static func fileName(_ sound: IntervalSignal.Sound) -> String { "interval-\(sound.rawValue).caf" }

    static func notificationSound(_ sound: IntervalSignal.Sound) -> UNNotificationSound {
        UNNotificationSound(named: UNNotificationSoundName(fileName(sound)))
    }

    static func play(_ sound: IntervalSignal.Sound) {
        // An alert sound vibrates along.
        AudioServicesPlayAlertSound(ids[sound] ?? kSystemSoundID_Vibrate)
    }

    private static let ids: [IntervalSignal.Sound: SystemSoundID] = Dictionary(
        uniqueKeysWithValues: IntervalSignal.Sound.allCases.compactMap { sound in
            guard let url = Bundle.main.url(forResource: "interval-\(sound.rawValue)", withExtension: "caf") else { return nil }
            var id: SystemSoundID = 0
            guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return nil }
            return (sound, id)
        }
    )
}
