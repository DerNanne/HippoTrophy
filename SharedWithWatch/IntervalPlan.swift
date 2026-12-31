import Foundation

/// An interval training as it is planned: a warm-up, a block of intervals
/// that repeats for a number of rounds, a cool-down. It is not stored. What is
/// stored are the phases it comes to, one set each, and it is read back from
/// them: the round stands in every set, so nothing has to be guessed.
nonisolated struct IntervalPlan: Equatable {
    struct Step: Equatable {
        var intensity: String
        var seconds: Int
        var setting: Double?
        /// The heart rate to train at.
        var target: Int?

        init(_ intensity: IntervalIntensity, seconds: Int, setting: Double? = nil, target: Int? = nil) {
            self.init(intensity: intensity.rawValue, seconds: seconds, setting: setting, target: target)
        }

        init(intensity: String, seconds: Int, setting: Double? = nil, target: Int? = nil) {
            self.intensity = intensity
            self.seconds = seconds
            self.setting = setting
            self.target = target
        }

        fileprivate init(_ phase: IntervalPhase) {
            self.init(intensity: phase.intensity, seconds: phase.seconds ?? 0, setting: phase.setting, target: phase.target)
        }

        fileprivate func phase(round: Int?) -> IntervalPhase {
            IntervalPhase(round: round, intensity: intensity, seconds: seconds > 0 ? seconds : nil, setting: setting, target: target)
        }
    }

    var warmUp: Step?
    var block: [Step]
    var rounds: Int
    var coolDown: Step?

    static let roundChoices = 1...50
    /// How many intervals a block takes; past that it is a list, not a block.
    static let maxSteps = 10
    /// What a new exercise starts with, until there is a last time.
    static let standard = IntervalPlan(block: [Step(.hard, seconds: 30), Step(.easy, seconds: 90)], rounds: 6)
    static let standardWarmUp = Step(.warmUp, seconds: 5 * 60)
    static let standardCoolDown = Step(.coolDown, seconds: 5 * 60)

    init(warmUp: Step? = nil, block: [Step], rounds: Int, coolDown: Step? = nil) {
        self.warmUp = warmUp
        self.block = block
        self.rounds = rounds
        self.coolDown = coolDown
    }

    /// The plan behind `phases`; nil without a single round. Phases changed
    /// one by one may be no such plan any more: then this is the closest one,
    /// and `phases` says so by being different.
    init?(_ phases: [IntervalPhase]) {
        guard let first = phases.firstIndex(where: { $0.round != nil }), let last = phases.lastIndex(where: { $0.round != nil }) else { return nil }
        let round = phases[first].round
        self.init(
            warmUp: phases[..<first].first.map(Step.init),
            block: phases[first...last].filter { $0.round == round }.map(Step.init),
            rounds: Set(phases.compactMap(\.round)).count,
            coolDown: phases[(last + 1)...].last.map(Step.init)
        )
    }

    var phases: [IntervalPhase] {
        [warmUp?.phase(round: nil)].compactMap(\.self)
            + (0..<max(0, rounds)).flatMap { round in block.map { $0.phase(round: round + 1) } }
            + [coolDown?.phase(round: nil)].compactMap(\.self)
    }

    var totalSeconds: Int { phases.reduce(0) { $0 + ($1.seconds ?? 0) } }

    /// `6 × Hard 0:30, Easy 1:30`.
    var blockText: String {
        "\(rounds) × \(block.map { $0.phase(round: nil).text }.joined(separator: ", "))"
    }

    /// `Warm-Up 5:00 · 6 × Hard 0:30, Easy 1:30 · Cool-Down 5:00`.
    var text: String {
        ([warmUp?.phase(round: nil).text, blockText, coolDown?.phase(round: nil).text] as [String?]).compactMap(\.self).joined(separator: " · ")
    }
}

/// What was trained of an interval training: the phases done.
nonisolated struct IntervalResult: Equatable {
    /// Rounds with every interval done, of all there were.
    let roundsDone: Int
    let rounds: Int
    let seconds: Int
    /// The block as it was planned, `Hard 0:30, Easy 1:30`.
    let block: String?

    init(phases: [IntervalPhase], isDone: [Bool]) {
        let numbers = Set(phases.compactMap(\.round))
        let open = Set(zip(phases, isDone).compactMap { phase, isDone in isDone ? nil : phase.round })
        rounds = numbers.count
        roundsDone = numbers.subtracting(open).count
        seconds = zip(phases, isDone).reduce(0) { $0 + ($1.1 ? $1.0.seconds ?? 0 : 0) }
        // The first round may have been cut short; most were not.
        let blocks = numbers.sorted().map { number in phases.filter { $0.round == number }.map(\.text).joined(separator: ", ") }
        let counts = Dictionary(blocks.map { ($0, 1) }, uniquingKeysWith: +)
        block = blocks.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) }
    }

    /// `6 rounds`, or `4 of 6 rounds`.
    var roundsText: String {
        roundsDone == rounds ? CountFormat.text(rounds, "round", "rounds") : "\(roundsDone) of \(CountFormat.text(rounds, "round", "rounds"))"
    }
}
