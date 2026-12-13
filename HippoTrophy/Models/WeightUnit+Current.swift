import Foundation

extension WeightUnit {
    /// The stored preference, for the places that format a weight outside a view
    /// and so cannot read `@AppStorage` — the report renderer, above all.
    /// `UserDefaults` is safe to read from any thread, so this is not tied to
    /// the main actor the way the views that write it are.
    nonisolated static var current: WeightUnit {
        UserDefaults.standard.string(forKey: SettingsKey.weightUnit)
            .flatMap(WeightUnit.init(rawValue:)) ?? .kilograms
    }
}
