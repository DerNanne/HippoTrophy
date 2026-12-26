import Foundation

/// Whether the sets of a workout have a tick. A tick tells what was done from
/// what was planned, and starts the rest; without either there is nothing for
/// it to say, and a set with a value in it was done.
nonisolated enum TickOff: String, CaseIterable, Identifiable, Codable {
    /// In a planned workout, and in one started empty while the rest timer
    /// needs the tick to start from.
    case automatic
    case always
    /// Not even in a planned workout. No rest is timed then.
    case never

    /// What the setting is until it is changed.
    static let standard = TickOff.automatic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .always: return "Always"
        case .never: return "Never"
        }
    }

    var explanation: String {
        switch self {
        case .automatic: return "Tick a set to mark it as done. Workouts you start empty have no ticks while the rest timer is off: every set you enter counts as done."
        case .always: return "Tick a set to mark it as done, in every workout."
        case .never: return "No ticks and no rest timer. When you finish, every set with a value counts as done. In a planned workout, delete the sets you skipped."
        }
    }

    func ticksSets(isPlanned: Bool, usesRestTimer: Bool) -> Bool {
        switch self {
        case .automatic: return isPlanned || usesRestTimer
        case .always: return true
        case .never: return false
        }
    }
}

nonisolated extension RunningWorkout {
    /// Whether its sets have a tick, outside the editor: Settings, and what
    /// this workout changed. One from before this was kept counts as planned.
    func ticksSets(defaults: UserDefaults) -> Bool {
        let tickOff = editorOverrides?.tickOff
            ?? defaults.string(forKey: SettingsKey.tickOff).flatMap(TickOff.init(rawValue:))
            ?? .standard
        let usesRestTimer = editorOverrides?.usesRestTimer
            ?? defaults.object(forKey: SettingsKey.usesRestTimer) as? Bool
            ?? true
        return tickOff.ticksSets(isPlanned: startedEmpty != true, usesRestTimer: usesRestTimer)
    }

    /// Whether a value in a set is enough to say it was done, before Finish
    /// says so: no ticks, and no plan the value could be from.
    func countsEnteredSets(defaults: UserDefaults) -> Bool {
        startedEmpty == true && !ticksSets(defaults: defaults)
    }
}
