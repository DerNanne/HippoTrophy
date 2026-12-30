import Foundation
import SwiftData

/// What the iPhone tells the watch, read out of the store. Reads only: a
/// template's `trainingCopy` would pull the copy into the store through its
/// gym, so what it decides is worked out here on values.
struct WatchContextBuilder {
    let context: ModelContext
    let defaults: UserDefaults

    func make(running: RunningWorkout?, watchWorkoutID: UUID?, applied: [UUID: Int], endings: [WorkoutEnding] = []) throws -> WatchContext {
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        let definitions = try context.fetch(FetchDescriptor<ExerciseDefinition>())
        let definitionsByID = Dictionary(definitions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ownNames = DocumentReader.ownNames(definitions)
        let allHistory = ExerciseHistory.fetch(in: context, excludingSession: running?.sessionID)
        let history = allHistory.latestLogged

        func workout(_ session: WorkoutSession, startedAt: Date?, overrides: EditorSettingsOverrides?, countsEntered: Bool = false) -> WatchWorkout {
            build(session, startedAt: startedAt, overrides: overrides, countsEntered: countsEntered, definitions: definitionsByID, ownNames: ownNames, history: history)
        }

        let runningSession = running.flatMap { running in sessions.first { $0.id == running.sessionID } }
        let watchSession = watchWorkoutID.flatMap { id in id == running?.sessionID ? nil : sessions.first { $0.id == id } }
        var made = WatchContext(
            weightUnitRawValue: defaults.string(forKey: SettingsKey.weightUnit) ?? WeightUnit.kilograms.rawValue,
            effortLayout: defaults.string(forKey: SettingsKey.watchEffortLayout).flatMap(WatchEffortLayout.init(rawValue:)) ?? .standard,
            templates: TemplateShelf(sessions).templates.map { workout($0, startedAt: nil, overrides: nil) },
            running: runningSession.map { workout($0, startedAt: running?.startedAt, overrides: running?.editorOverrides, countsEntered: running?.countsEnteredSets(defaults: defaults) == true) },
            watchWorkout: watchSession.map { workout($0, startedAt: $0.date, overrides: nil) },
            applied: applied,
            measuresHeartRate: defaults.object(forKey: SettingsKey.measuresHeartRate) as? Bool,
            savesToHealth: defaults.object(forKey: SettingsKey.savesToHealth) as? Bool,
            endings: endings
        )
        let workouts = made.templates + [made.running, made.watchWorkout].compactMap(\.self)
        made.history = pastTimes(of: workouts.flatMap(\.exercises), in: allHistory, besides: watchSession?.id)
        return made
    }

    /// The last times of each exercise, by its definition, which is what the
    /// watch knows it by: once each, however many templates it is in.
    /// `trainedNow` is a workout still going on, which is not its own history.
    private func pastTimes(of exercises: [WatchExercise], in history: ExerciseHistory, besides trainedNow: UUID?) -> [UUID: [WatchPastTime]] {
        let identities = Dictionary(
            exercises.map { ($0.definitionID, ExerciseIdentity(name: $0.name, catalogKey: $0.catalogKey)) },
            uniquingKeysWith: { first, _ in first }
        )
        let unit = WeightUnit.current
        let earlier = ExerciseHistory(entries: history.entries, excludingSession: trainedNow)
        let times = earlier.lastLogged(WatchPastTime.count, of: Set(identities.values))
            .mapValues { $0.compactMap { WatchPastTime(entry: $0, unit: unit) } }
        return identities.compactMapValues { times[$0] }.filter { !$0.value.isEmpty }
    }

    private func build(
        _ session: WorkoutSession,
        startedAt: Date?,
        overrides: EditorSettingsOverrides?,
        countsEntered: Bool,
        definitions: [UUID: ExerciseDefinition],
        ownNames: [UUID: String],
        history: [ExerciseIdentity: ExerciseEntry]
    ) -> WatchWorkout {
        let entries = session.exercises.sorted { $0.orderIndex < $1.orderIndex }

        /// The side an exercise starts with: a template's, or else the last
        /// time's, or else left, as in `trainingCopy`. In a workout, its own.
        func startSide(of entry: ExerciseEntry) -> ExerciseSide? {
            guard session.isTemplate, entry.unilateralMode != .bilateral, !entry.hasChosenOrder else {
                return entry.startSideRawValue.flatMap(ExerciseSide.init(rawValue:))
            }
            return entry.statedStartSide
                ?? history[entry.identity]?.startSideRawValue.flatMap(ExerciseSide.init(rawValue:))
                ?? .left
        }

        // With none timed, an exercise's own goes too; 0 stands for no rest.
        let timesRests = timesRests(overrides)
        let groups = ExerciseGrouping.groups(entries)
        let exercises = groups.flatMap { group -> [WatchExercise] in
            let restDefinition = definitions[(SupersetPair(group)?.b ?? group[0]).definitionID]
            return group.map { entry in
                WatchExercise(
                    id: entry.id,
                    name: entry.name,
                    orderIndex: entry.orderIndex,
                    definitionID: entry.definitionID,
                    catalogKey: entry.catalogKey,
                    instructions: entry.instructions,
                    supersetID: entry.supersetID,
                    modeRawValue: entry.unilateralMode.rawValue,
                    effortScale: entry.effortScale,
                    assistanceRawValue: entry.assistanceRawValue,
                    startSideRawValue: startSide(of: entry)?.rawValue,
                    machineID: entry.machine?.id,
                    machineName: entry.machine?.name,
                    tracksSets: entry.tracksSets(among: Array(definitions.values)),
                    restSeconds: timesRests ? restDefinition?.restSeconds : nil,
                    categoryRawValue: definitions[entry.definitionID]?.category?.rawValue
                )
            }
        }
        let sets = groups.flatMap { group -> [SetEntry] in
            SupersetPair(group)?.orderedSets ?? group.flatMap { $0.setsInOrder(startingWith: startSide(of: $0)) }
        }

        let isPlan = session.isTemplate && session.plannedFor != nil
        return WatchWorkout(
            id: session.id,
            name: session.name,
            notes: session.notes,
            gymID: session.gym?.id,
            startedAt: startedAt,
            usesUpID: isPlan ? session.id : nil,
            usesUpMark: isPlan ? PlanMark.of(session, ownNames: ownNames) : nil,
            defaultRestSeconds: timesRests ? overrides?.defaultRestSeconds ?? defaults.object(forKey: SettingsKey.defaultRestSeconds) as? Int ?? RestDuration.defaultSeconds : 0,
            betweenSidesRestSeconds: timesRests ? overrides?.betweenSidesRestSeconds ?? defaults.object(forKey: SettingsKey.betweenSidesRestSeconds) as? Int ?? RestDuration.defaultBetweenSidesSeconds : 0,
            timesSets: overrides?.timesSets ?? defaults.object(forKey: SettingsKey.timesSets) as? Bool ?? true,
            exercises: exercises,
            sets: sets.map { set in
                WatchSet(
                    id: set.id,
                    exerciseID: set.exercise?.id ?? UUID(),
                    setNumber: set.setNumber,
                    sideRawValue: set.sideRawValue,
                    sideOrder: set.sideOrder,
                    supersetPosition: set.supersetPosition,
                    // Entered on an iPhone without ticks, it is not left to do.
                    // Intervals are planned, not entered.
                    isDone: set.isDone || countsEntered && set.hasValues && set.clocked.clock == nil && set.intervalPhase == nil,
                    doneAt: set.doneAt,
                    timing: set.timing,
                    effortValue: set.effortValue,
                    values: set.sortedValues.map { value in
                        WatchValue(
                            fieldKey: value.fieldKey,
                            label: value.label,
                            kindRawValue: value.typeRawValue,
                            orderIndex: value.orderIndex,
                            text: value.textValue,
                            number: value.numberValue,
                            hint: hint(for: value, in: set, history: history)
                        )
                    }
                )
            }
        )
    }

    /// Whether a tick starts a rest, by Settings and what the workout changed:
    /// as in `EditorSettings.inEffect`, not with the rest timer off, nor where
    /// there are no ticks to start one.
    private func timesRests(_ overrides: EditorSettingsOverrides?) -> Bool {
        let usesRestTimer = overrides?.usesRestTimer ?? defaults.object(forKey: SettingsKey.usesRestTimer) as? Bool ?? true
        let tickOff = overrides?.tickOff ?? defaults.string(forKey: SettingsKey.tickOff).flatMap(TickOff.init(rawValue:)) ?? .standard
        return usesRestTimer && tickOff != .never
    }

    /// What the field held in the same set the last time, or in the last set
    /// on that side if there were fewer. Only of the same kind: help is not a
    /// weight to start from. A heart rate is measured or typed: last time's
    /// is none to log again. An interval says what is planned: what it leaves
    /// open was not forgotten.
    private func hint(for value: FieldValue, in set: SetEntry, history: [ExerciseIdentity: ExerciseEntry]) -> Double? {
        guard value.type != .text, value.type != .heartRate, set.intervalPhase == nil, let entry = set.exercise, let last = history[entry.identity] else { return nil }
        let sets = last.doneSets.filter { $0.side == set.side }
        let source = sets.first { $0.setNumber == set.setNumber } ?? sets.last
        let earlier = source?.values.first { $0.fieldKey == value.fieldKey }
        return earlier?.type == value.type ? earlier?.numberValue : nil
    }
}
