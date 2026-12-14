import type { BackupFile, EntryRecord, ExerciseRecord, SetRecord, ValueRecord, WorkoutRecord } from './backup'

/**
 * The training a backup holds, read the way the app reads its store: which
 * exercise an entry means, which sets count, what an exercise trains. The
 * rules are the app's — each names the Swift it follows.
 */

/** `String.exerciseKey`: trimmed, lower case. */
export function exerciseKey(name: string): string {
  return name.trim().toLocaleLowerCase()
}

/**
 * `ExerciseIdentity`: a catalog exercise is its key, an own one its folded
 * name. Written `catalog:<key>` or `own:<name>`.
 */
export function identity(name: string, catalogKey: string | undefined): string {
  return catalogKey != null ? `catalog:${catalogKey}` : `own:${exerciseKey(name)}`
}

export const muscleGroups = [
  'chest', 'back', 'traps', 'shoulders', 'biceps', 'triceps', 'forearms',
  'core', 'glutes', 'quads', 'hamstrings', 'adductors', 'abductors', 'calves',
] as const
export type MuscleGroup = (typeof muscleGroups)[number]

export const muscleNames: Record<MuscleGroup, string> = {
  chest: 'Chest', back: 'Back', traps: 'Traps', shoulders: 'Shoulders', biceps: 'Biceps',
  triceps: 'Triceps', forearms: 'Forearms', core: 'Core', glutes: 'Glutes', quads: 'Quads',
  hamstrings: 'Hamstrings', adductors: 'Adductors', abductors: 'Abductors', calves: 'Calves',
}

/** `MuscleGroup.from(raw:)`: any casing, unknown names dropped. */
export function muscle(raw: string): MuscleGroup | undefined {
  const trimmed = raw.trim().toLocaleLowerCase()
  return muscleGroups.find((group) => group === trimmed)
}

export const categories = ['Strength', 'Cardio', 'Mobility', 'Isometrics'] as const

/** `ExerciseCategory.resolve`: a known category in any casing, else none. */
export function category(name: string | undefined): string | undefined {
  const trimmed = name?.trim().toLocaleLowerCase()
  return categories.find((known) => known.toLocaleLowerCase() === trimmed)
}

/** `MuscleTargets`: the main muscles, and the ones along the way that are not main ones too. */
export interface Targets {
  primary: MuscleGroup[]
  secondary: MuscleGroup[]
}

export function targets(exercise: ExerciseRecord): Targets {
  const primary = exercise.muscleGroupNames.map(muscle).filter((m): m is MuscleGroup => m != null)
  const secondary = (exercise.secondaryMuscleGroupNames ?? [])
    .map(muscle)
    .filter((m): m is MuscleGroup => m != null && !primary.includes(m))
  return { primary, secondary }
}

// MARK: - Sets

/** `FieldValue.type`: an unknown type reads as a plain number. */
function valueOf(set: SetRecord, type: string): ValueRecord | undefined {
  return set.values.find((value) => (knownTypes.has(value.type) ? value.type : 'number') === type)
}
const knownTypes = new Set(['weight', 'reps', 'assistance', 'text', 'number', 'time', 'heartRate'])

export function isDone(set: SetRecord): boolean {
  return set.done ?? true
}

/** `FieldValue.isEmpty`: no number and no text but blanks. */
function isEmpty(value: ValueRecord): boolean {
  return value.number == null && (value.text?.trim() ?? '') === ''
}

/** `SetEntry.hasLoggedData`: done, with a value in it — what counts as a set. */
export function counts(set: SetRecord): boolean {
  return isDone(set) && set.values.some((value) => !isEmpty(value))
}

export function weightKg(set: SetRecord): number | undefined {
  return valueOf(set, 'weight')?.number ?? undefined
}

export function assistanceKg(set: SetRecord): number | undefined {
  return valueOf(set, 'assistance')?.number ?? undefined
}

/** `SetEntry.reps`: the number, cut to a whole one. */
export function reps(set: SetRecord): number | undefined {
  const number = valueOf(set, 'reps')?.number
  return number == null ? undefined : Math.trunc(number)
}

/** `SetEntry.logsWeightAndReps`: a weight or help field, and a reps field — filled or not. */
export function logsWeightAndReps(set: SetRecord): boolean {
  return (valueOf(set, 'weight') != null || valueOf(set, 'assistance') != null) && valueOf(set, 'reps') != null
}

// MARK: - Entries and workouts

/** `ExerciseEntry.setCount` */
export function entrySetCount(entry: EntryRecord): number {
  return entry.sets.filter(counts).length
}

/** `ExerciseEntry.belongsInHistory`: a set with something in it, or a note. */
export function belongsInHistory(entry: EntryRecord): boolean {
  return entry.sets.some(counts) || entry.notes.trim() !== ''
}

/** `WorkoutSession.setCount`: what a workout is worth in the activity graph. */
export function workoutSetCount(workout: WorkoutRecord): number {
  return workout.exercises.reduce((sum, entry) => sum + entrySetCount(entry), 0)
}

/** One entry with the workout it is in. */
export interface Logged {
  entry: EntryRecord
  workout: WorkoutRecord
  date: Date
  identity: string
}

/**
 * Every entry of every workout trained. A backup's `workouts` are trained
 * ones; templates are apart.
 */
export function loggedEntries(file: BackupFile): Logged[] {
  return (file.workouts ?? []).flatMap((workout) =>
    workout.exercises.map((entry) => ({
      entry,
      workout,
      date: new Date(workout.date),
      identity: identity(entry.exercise, entry.catalogKey),
    })),
  )
}

/** The exercises of the file by identity — the last of one identity wins, as in the app's lookup. */
export function exercisesByIdentity(file: BackupFile): Map<string, ExerciseRecord> {
  const map = new Map<string, ExerciseRecord>()
  for (const exercise of file.exercises ?? []) map.set(identity(exercise.name, exercise.catalogKey), exercise)
  return map
}
