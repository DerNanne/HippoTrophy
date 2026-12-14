import Foundation

/// The key a field of the user's own is stored under: what its values in
/// every logged set are found by.
///
/// Weight and Reps have fixed keys (`FieldType.standardKey`). Any other field
/// gets `f_` and eight hex digits drawn at random, so that two devices adding
/// a field to the same exercise never give one key to two different fields.
/// Counting up, as it was, does exactly that. Fields from then keep the keys
/// they have (`f1`, `f2`, …): a key is only ever compared, never read.
enum FieldKey {
    nonisolated static func fresh() -> String {
        String(format: "f_%08x", UInt32.random(in: UInt32.min...UInt32.max))
    }
}
