import CryptoKit
import Foundation

/// What a planned workout read like, in a few characters. The watch gets it
/// with its copy of the plan and sends it back with the workout started from
/// that: a plan that reads otherwise by then was changed meanwhile, here or
/// on another device, and is not what was trained.
///
/// It reads as the sync does, so both mean the same by a change.
@MainActor
enum PlanMark {
    /// Whether it lies in Recently Deleted does not count: what it plans is
    /// the same.
    static func of(_ plan: WorkoutSession, ownNames: [UUID: String], calendar: Calendar = .current) -> String? {
        var record = DocumentReader.template(plan, ownNames: ownNames, calendar: calendar)
        record.deletedAt = nil
        guard let data = try? SyncDocument.encoder.encode(record) else { return nil }
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether a workout started from `plan` when it read as `mark` uses it
    /// up. A watch app from before there were marks sends none, and then it
    /// does, as it did.
    static func usesUp(_ plan: WorkoutSession, readAs mark: String?, ownNames: [UUID: String], calendar: Calendar = .current) -> Bool {
        guard let mark else { return true }
        return mark == of(plan, ownNames: ownNames, calendar: calendar)
    }
}
