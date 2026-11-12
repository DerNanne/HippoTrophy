import Foundation

extension EffortScale {
    /// The scale a newly added entry starts with, from the settings.
    nonisolated static var forNewEntries: EffortScale {
        UserDefaults.standard.string(forKey: SettingsKey.effortScale)
            .flatMap(EffortScale.init(rawValue:)) ?? defaultForNewEntries
    }
}
