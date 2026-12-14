import Foundation

/// One earlier time an exercise was trained, as the watch's history page shows
/// it. The iPhone writes the values out, in the unit it is set to: the watch
/// has nothing to work out, and what it shows reads as it does over there.
struct WatchPastTime: Codable, Equatable {
    var date: Date
    /// What the ratings of that day mean; the exercise may be rated on
    /// another scale by now.
    var effortScale: EffortScale
    var sets: [WatchPastSet]

    /// How many times back the watch looks. Enough to see where a weight is
    /// going; the rest is on the iPhone.
    static let count = 10
}

/// A set done back then, a line of its own.
struct WatchPastSet: Codable, Equatable {
    /// Nil for a set that is not one side's.
    var sideRawValue: String?
    /// What the line begins with: `60 kg`, `20 kg assist`, a dash for a set
    /// without a weight, or the time of a ride.
    var load: String?
    /// `8 reps`, or how long a hold was.
    var count: String?
    /// The other fields: `Level 4 · 132 bpm`.
    var details: String?
    var effortValue: Double?

    var side: SetSide {
        sideRawValue.flatMap(SetSide.init(rawValue:)) ?? .both
    }
}
