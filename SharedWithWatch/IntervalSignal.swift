import Foundation

/// The signal at a change of phase: when it comes, what it sounds like and
/// what a locked screen reads.
nonisolated struct IntervalSignal: Equatable {
    enum Sound: String, CaseIterable {
        case harder
        case easier
        case finished
    }

    let at: Date
    let sound: Sound
    let title: String
    let body: String

    /// What comes with the change from one phase to the next; nil for the end.
    static func sound(from phase: IntervalPhase, to next: IntervalPhase?) -> Sound {
        guard let next else { return .finished }
        // Two alike, or words nobody knows: something begins.
        guard let before = phase.level, let after = next.level else { return .harder }
        return after.rank < before.rank || (after.rank == 0 && before.rank == 0) ? .easier : .harder
    }

    /// Every signal still to come, none while the training stands still.
    static func upcoming(_ status: IntervalStatus, exerciseName: String, at now: Date) -> [IntervalSignal] {
        let timeline = status.timeline(at: now)
        return timeline.indices.compactMap { index in
            guard let end = timeline[index].end else { return nil }
            let next = timeline.indices.contains(index + 1) ? timeline[index + 1].phase : nil
            let sound = sound(from: timeline[index].phase, to: next)
            guard let next else {
                return IntervalSignal(at: end, sound: sound, title: "Intervals Done", body: exerciseName)
            }
            let round = next.round.map { "Round \($0) of \(status.rounds)" }
            return IntervalSignal(at: end, sound: sound, title: next.text, body: [next.settingText, next.targetText, round, exerciseName].compactMap(\.self).joined(separator: " · "))
        }
    }
}
