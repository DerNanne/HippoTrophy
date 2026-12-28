import Foundation

/// The key a field of the user's own is stored under: what its values in
/// every logged set are found by.
///
/// Weight and Reps have fixed keys (`FieldType.standardKey`). Any other field
/// gets `f_` and eight hex digits drawn at random, so that two devices adding
/// a field to the same exercise never give one key to two different fields.
/// Counting up, as it was, does exactly that. Fields from then keep the keys
/// they have (`f1`, `f2`, …). Keys are compared; the one thing read off one
/// is whether it was drawn, because only then two that are the same mean the
/// same field.
enum FieldKey {
    nonisolated static func isDrawn(_ key: String) -> Bool {
        key.wholeMatch(of: /f_[0-9a-f]{8}/) != nil
    }

    nonisolated static func fresh() -> String {
        String(format: "f_%08x", UInt32.random(in: UInt32.min...UInt32.max))
    }
}
