import Foundation

/// One value of a set as far as intervals go: `FieldValue` on the iPhone,
/// `WatchValue` on the watch.
protocol IntervalValue {
    var label: String { get }
    var kindRawValue: String { get }
    var text: String? { get }
    var number: Double? { get }
}

/// How hard a phase is meant. What a set stores is the plain word, so a phase
/// may say anything else too: it runs just the same, only without a color.
nonisolated enum IntervalIntensity: String, CaseIterable, Identifiable {
    case warmUp = "Warm-Up"
    case easy = "Easy"
    case medium = "Medium"
    case hard = "Hard"
    case allOut = "All Out"
    case coolDown = "Cool-Down"

    var id: String { rawValue }

    /// What an interval can be. Warming up and cooling down stand outside the
    /// rounds.
    static let choices: [IntervalIntensity] = [.easy, .medium, .hard, .allOut]

    init?(text: String) {
        guard let found = Self.allCases.first(where: { $0.rawValue.exerciseKey == text.exerciseKey }) else { return nil }
        self = found
    }

    /// Which of two is harder, for the sound at the change.
    var rank: Int {
        switch self {
        case .warmUp, .easy, .coolDown: return 0
        case .medium: return 1
        case .hard: return 2
        case .allOut: return 3
        }
    }
}

/// The fields that make an exercise one of intervals, known like every field
/// by title and kind: a round, how hard it is meant, and how long. So an
/// exercise of the user's own with these three runs like the catalog's.
nonisolated enum IntervalField {
    static let round = "Round"
    static let intensity = "Intensity"
    /// Beats per minute to train at. A number and no heart rate: what is
    /// planned must never pass for what was measured.
    static let target = "Target HR"

    enum Role: Equatable {
        case round
        case intensity
        case duration
        /// What is set on the machine, level or incline: planned like the
        /// duration. The first number that is nothing else here.
        case setting
        /// The heart rate to train at.
        case target
        /// Distance, heart rate and the like: known only afterwards.
        case result
    }

    /// What each of an exercise's fields is; nil for one without intervals.
    static func roles(of fields: [(label: String, kind: String)]) -> [Role]? {
        func index(_ kind: String, _ title: String?) -> Int? {
            fields.firstIndex { $0.kind == kind && (title == nil || $0.label.exerciseKey == title?.exerciseKey) }
        }
        guard let round = index("number", round), let intensity = index("text", intensity), let duration = index("time", nil) else { return nil }
        let target = index("number", target)
        let setting = fields.indices.first { index in
            index != round && index != target && fields[index].kind == "number" && !fields[index].label.exerciseKey.hasPrefix("distance")
        }
        return fields.indices.map { index in
            switch index {
            case round: return .round
            case intensity: return .intensity
            case duration: return .duration
            case setting: return .setting
            case target: return .target
            default: return .result
            }
        }
    }
}

/// One stretch of an interval training: warming up, an interval of a round, or
/// cooling down. In the store it is a set, with a field for each of these.
nonisolated struct IntervalPhase: Codable, Hashable {
    /// Nil before the rounds and after them.
    var round: Int?
    var intensity: String
    /// Nil for one that goes on until it is skipped.
    var seconds: Int?
    /// The level, the incline.
    var setting: Double?
    /// What that field is called; a plan does not say.
    var settingLabel: String?
    /// The heart rate to train at, in beats per minute.
    var target: Int?

    var level: IntervalIntensity? { IntervalIntensity(text: intensity) }

    /// The phase as long as it was meant, where its clock ended early.
    func planned(by timing: SetTiming?) -> IntervalPhase {
        var phase = self
        if let planned = timing?.plannedSeconds { phase.seconds = planned }
        return phase
    }

    /// What to call it; one planned without a word is still something to do.
    var name: String { intensity.isEmpty ? "Interval" : intensity }

    /// `Level 9`; nil where there is nothing to set.
    var settingText: String? {
        setting.map { "\(settingLabel ?? "") \($0.formatted(.number.grouping(.never)))" }
    }

    /// `Target 150 bpm`; nil without one.
    var targetText: String? {
        target.map { "Target \($0) bpm" }
    }

    /// The heart rate of a phase that was measured or typed in: `148 bpm`, or
    /// `148 of 150 bpm` against a target.
    func heartRateText(_ beats: Int) -> String {
        "\(beats)\(target.map { " of \($0)" } ?? "") bpm"
    }

    /// `Hard 0:30`.
    var text: String {
        seconds.map { "\(name) \(DurationFormat.text(forSeconds: $0))" } ?? name
    }
}

extension IntervalPhase {
    /// Nil for a set of an exercise without intervals.
    init?<Value: IntervalValue>(_ values: [Value]) {
        guard let roles = IntervalField.roles(of: values.map { ($0.label, $0.kindRawValue) }) else { return nil }
        func value(_ role: IntervalField.Role) -> Value? { roles.firstIndex(of: role).map { values[$0] } }
        self.init(
            round: value(.round)?.number.flatMap(Self.whole),
            intensity: (value(.intensity)?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            seconds: value(.duration)?.number.flatMap(Self.whole).flatMap { $0 > 0 ? $0 : nil },
            setting: value(.setting)?.number,
            settingLabel: value(.setting)?.label,
            target: value(.target)?.number.flatMap(Self.whole).flatMap { $0 > 0 ? $0 : nil }
        )
    }

    /// A field takes any number that can be typed, and `Int` ends the app over
    /// one it cannot hold.
    private static func whole(_ number: Double) -> Int? {
        Int(exactly: number.rounded(.towardZero))
    }
}
