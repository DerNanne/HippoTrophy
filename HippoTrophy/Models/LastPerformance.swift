import Foundation

/// What an exercise looked like the last time it was logged, condensed to the
/// one line the editor shows under its name.
///
/// It holds values rather than the `ExerciseEntry` it was read from: the editor
/// collects every summary once when it opens, and a stored entry could be
/// deleted underneath a reference that lives that long. Weights stay in
/// kilograms, the way everything is stored, so the line is rendered in whatever
/// unit is set at the moment it is drawn.
struct LastPerformance: Equatable {
    struct LoggedSet: Equatable {
        var side: SetSide
        var reps: Int
        var weightKg: Double
        /// The help of an assisted set, in place of the weight.
        var assistanceKg: Double? = nil
    }

    struct Field: Equatable {
        var label: String
        var text: String
    }

    var date: Date
    var mode: UnilateralMode
    var sets: [LoggedSet]
    var fields: [Field]

    /// `nil` when the entry holds nothing worth a line — a set list that is all
    /// zeroes reads as "not logged" rather than as a session at zero kilograms.
    init?(entry: ExerciseEntry) {
        guard let date = entry.session?.date else { return nil }
        // The last set of intervals is the cool-down, which says nothing.
        if let result = entry.intervalResult {
            let block = result.block.map { Field(label: "\(result.roundsText) of", text: $0) }
            let total = Field(label: "Total", text: DurationFormat.text(forSeconds: result.seconds))
            self.init(date: date, mode: entry.unilateralMode, sets: [], fields: [block, total].compactMap(\.self))
            return
        }

        // Weight training reads as sets, and so do reps on their own; anything
        // else as the values of the last set, which for an exercise without
        // sets is the only one.
        let logged = entry.doneSets
            .filter { $0.logsWeightAndReps || $0.logsOnlyReps }
            .compactMap { set -> LoggedSet? in
                let reps = set.reps ?? 0
                let weight = set.weightKg ?? 0
                let assistance = set.assistanceKg
                guard reps > 0 || weight > 0 || assistance != nil else { return nil }
                return LoggedSet(side: set.side, reps: reps, weightKg: weight, assistanceKg: assistance)
            }
        let filled = logged.isEmpty
            ? (entry.doneSets.last?.sortedValues ?? [])
                .filter { !$0.isEmpty }
                .map { Field(label: $0.label, text: $0.displayText(unit: .current)) }
            : []
        guard !filled.isEmpty || !logged.isEmpty else { return nil }
        self.init(date: date, mode: entry.unilateralMode, sets: logged, fields: filled)
    }

    private init(date: Date, mode: UnilateralMode, sets: [LoggedSet], fields: [Field]) {
        self.date = date
        self.mode = mode
        self.sets = sets
        self.fields = fields
    }

    /// The line itself, e.g. `3 days ago: 60 kg × 8, 8, 8`.
    func summary(unit: WeightUnit) -> String {
        "\(age(now: .now)): \(performance(unit: unit))"
    }

    /// The same line for VoiceOver, which would read `60 kg × 8, 8` as a string
    /// of symbols.
    func spokenSummary(unit: WeightUnit) -> String {
        "Last time, \(age(now: .now)): \(spokenPerformance(unit: unit))"
    }

    /// What was done, without when — `60 kg × 8, 8, 8`. For a list that already
    /// says the date, like a muscle group's history.
    func performance(unit: WeightUnit) -> String {
        body(unit: unit, spoken: false)
    }

    func spokenPerformance(unit: WeightUnit) -> String {
        body(unit: unit, spoken: true)
    }

    /// How long ago it was; see `DayAge`.
    func age(now: Date, calendar: Calendar = .current) -> String {
        DayAge.text(of: date, now: now, calendar: calendar)
    }

    /// Sets first, then the fields, each part left out when it is empty.
    private func body(unit: WeightUnit, spoken: Bool) -> String {
        let fieldText = fields
            .map { spoken ? "\($0.label): \($0.text)" : "\($0.label) \($0.text)" }
            .joined(separator: spoken ? ", " : " · ")
        guard !sets.isEmpty else { return fieldText }
        let setText = setBody(unit: unit, spoken: spoken)
        return fields.isEmpty ? setText : "\(setText)\(spoken ? ", " : " · ")\(fieldText)"
    }

    private func setBody(unit: WeightUnit, spoken: Bool) -> String {
        switch mode {
        case .bilateral:
            return setList(sets, unit: unit, spoken: spoken)
        case .oneSided:
            // Both sides were trained, so the sets are written down once; only
            // the mode says the weight is what a single side moved.
            let list = setList(sets, unit: unit, spoken: spoken)
            return "\(list) per side"
        case .perSide:
            // Sides logged apart are the case where the two numbers differ, so
            // showing only one of them would hide exactly what was logged.
            let parts = [(SetSide.left, "L", "Left"), (SetSide.right, "R", "Right")]
                .compactMap { side, short, spokenName -> String? in
                    let sideSets = sets.filter { $0.side == side }
                    guard !sideSets.isEmpty else { return nil }
                    let list = setList(sideSets, unit: unit, spoken: spoken)
                    return spoken ? "\(spokenName): \(list)" : "\(short)\u{00A0}\(list)"
                }
            // A dash between the sides, where the sets themselves are separated
            // by a mid-dot: with one separator for both, the point where the
            // left side ends and the right begins disappears into the line.
            return parts.isEmpty
                ? setList(sets, unit: unit, spoken: spoken)
                : parts.joined(separator: spoken ? ", " : " — ")
        }
    }

    /// The weights of the line in the order they stand in it.
    func loads(unit: WeightUnit) -> [String] {
        let sides = mode == .perSide ? [SetSide.left, .right].map { side in sets.filter { $0.side == side } } : [sets]
        return (sides.allSatisfy(\.isEmpty) ? [sets] : sides)
            .flatMap { Self.runs(of: $0) { $0.load(unit: unit) } }
            .compactMap { $0[0].load(unit: unit) }
    }

    /// The weight first, which is what one looks for, then the reps of every
    /// set at it: `60 kg × 8, 8 · 62.5 kg × 6`. Out loud the sets are counted
    /// instead, the way they get said anyway: two sets of eight at sixty.
    private func setList(_ sets: [LoggedSet], unit: WeightUnit, spoken: Bool) -> String {
        if spoken {
            return Self.runs(of: sets) { [$0.load(unit: unit), String($0.reps)] }
                .map { Self.spokenTerm(count: $0.count, of: $0[0], unit: unit) }
                .joined(separator: ", ")
        }
        return Self.runs(of: sets) { $0.load(unit: unit) }
            .map { Self.term($0, unit: unit) }
            .joined(separator: " · ")
    }

    /// Sets in a row that share what `key` says of them.
    private static func runs<Key: Equatable>(of sets: [LoggedSet], by key: (LoggedSet) -> Key) -> [[LoggedSet]] {
        sets.reduce(into: []) { runs, set in
            if let last = runs.last?.last, key(last) == key(set) {
                runs[runs.count - 1].append(set)
            } else {
                runs.append([set])
            }
        }
    }

    private static func term(_ run: [LoggedSet], unit: WeightUnit) -> String {
        let reps = run.map { String($0.reps) }.joined(separator: ", ")
        guard let load = run[0].load(unit: unit) else {
            return run.count == 1 ? CountFormat.text(run[0].reps, "rep", "reps") : "\(reps) reps"
        }
        return run.allSatisfy { $0.reps == 0 } ? load : "\(load) × \(reps)"
    }

    private static func spokenTerm(count: Int, of set: LoggedSet, unit: WeightUnit) -> String {
        let base = "\(CountFormat.text(count, "set", "sets")) of \(set.reps)"
        if let assistance = set.assistanceKg {
            return "\(base) with \(unit.number(fromKilograms: assistance)) \(unit.spokenName) of assistance"
        }
        guard set.weightKg > 0 else { return base }
        return "\(base) at \(unit.number(fromKilograms: set.weightKg)) \(unit.spokenName)"
    }
}

extension LastPerformance.LoggedSet {
    /// `60 kg`, or `20 kg assist`. A weight of zero is left off rather than
    /// printed: bodyweight sets are logged that way, and `0 kg` claims a
    /// measurement that was never made. Help is printed whatever it is —
    /// `0 kg assist` was set on the machine.
    func load(unit: WeightUnit) -> String? {
        if let assistanceKg { return "\(unit.formatted(kilograms: assistanceKg)) assist" }
        return weightKg > 0 ? unit.formatted(kilograms: weightKg) : nil
    }
}
