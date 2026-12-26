import type { EntryRecord, ExerciseRecord, TemplateRecord, WorkoutRecord } from './backup'

/**
 * A change as the page describes it: the record as it shall be, and the one
 * it was made on (`base`), both as the page shows them. `applying.ts` brings
 * it into the document. None of this leaves the page.
 */
export type SyncOperation =
  | { op: 'putTemplate'; template: SyncTemplate; base?: SyncTemplate }
  | { op: 'deleteTemplate'; id: string; base: SyncTemplate }
  | { op: 'orderTemplates'; ids: string[] }
  | { op: 'putWorkout'; workout: SyncWorkout; base?: SyncWorkout }
  | { op: 'deleteWorkout'; id: string; base: SyncWorkout }
  | { op: 'putExercise'; exercise: SyncExercise; base?: SyncExercise }
  | { op: 'deleteExercise'; base: SyncExercise }
  | { op: 'putGym'; gym: SyncGym; base?: SyncGym }
  | { op: 'deleteGym'; base: SyncGym }
  | { op: 'putMachine'; machine: SyncMachine; base?: SyncMachine }
  | { op: 'deleteMachine'; base: SyncMachine }
  | { op: 'mergeExercise'; base: SyncExercise; into: SyncMergeTarget; fields: SyncFieldMove[] }

/** A gym and the names of the machines standing in it. */
export interface SyncGym {
  name: string
  machines: string[]
}

/** A machine, without its photo, which no editor here touches. */
export interface SyncMachine {
  name: string
}

export interface SyncValue {
  key: string
  label: string
  type: string
  text?: string
  number?: number
  /** Only in a draft: what was typed and cannot be read, in the value's place. Nothing is saved while there is one. */
  typed?: string
}

export interface SyncSet {
  /** Which set of the document it is; none for a new one. */
  id?: string
  side: string
  effort?: number
  supersetPosition?: number
  sideOrder?: number
  done: boolean
  values: SyncValue[]
}

export interface SyncEntry {
  /** Which entry of the document it is, and which own exercise that is of. */
  id?: string
  own?: string
  exercise: string
  catalogKey?: string
  notes: string
  instructions: string
  mode: string
  assistance: string
  effortScale: string
  supersetGroup?: number
  machine?: string
  startSide?: string
  sets: SyncSet[]
}

export interface SyncTemplate {
  id: string
  name: string
  notes: string
  /** When it was deleted, for one in Recently Deleted. */
  deletedAt?: string
  plannedFor?: string
  gym?: string
  exercises: SyncEntry[]
}

export interface SyncWorkout {
  id: string
  name: string
  date: string
  notes: string
  durationSeconds?: number
  /** As `typed` is for a value. */
  durationTyped?: string
  gym?: string
  exercises: SyncEntry[]
}

export interface SyncField {
  key: string
  label: string
  type: string
}

/** One of the user's own exercises, without its photo, which no editor here touches. */
export interface SyncExercise {
  name: string
  category: string
  muscleGroupNames: string[]
  secondaryMuscleGroupNames: string[]
  tracksSets: boolean
  sides: string
  offersAssistance: boolean
  fields: SyncField[]
  restSeconds?: number
  /** As `typed` is for a value. */
  restTyped?: string
}

/** What an own exercise is merged into: another own one, or the catalog's under `catalogKey`; `exercise` as the page shows it. */
export interface SyncMergeTarget {
  catalogKey?: string
  exercise: SyncExercise
}

/** Where one field's values go: a target field of the same type (`to`), or, without `to`, onto the target as a new field. */
export interface SyncFieldMove {
  from: string
  to?: string
}

/** Only the keys that are set, so that two are compared by what they say. */
function defined<T extends object>(value: T): T {
  return Object.fromEntries(Object.entries(value).filter(([, v]) => v !== undefined && v !== null)) as T
}

function syncEntry(entry: EntryRecord): SyncEntry {
  return defined({
    id: entry.id,
    own: entry.own,
    exercise: entry.exercise,
    catalogKey: entry.catalogKey,
    notes: entry.notes,
    instructions: entry.instructions ?? '',
    mode: entry.mode,
    assistance: entry.assistance ?? 'unassisted',
    effortScale: entry.effortScale,
    supersetGroup: entry.supersetGroup,
    machine: entry.machine,
    startSide: entry.startSide,
    sets: entry.sets.map((set) =>
      defined({
        id: set.id,
        side: set.side,
        effort: set.effort,
        supersetPosition: set.supersetPosition,
        sideOrder: set.sideOrder,
        done: set.done ?? true,
        values: set.values.map((v) => defined({ key: v.key, label: v.label, type: v.type, text: v.text, number: v.number })),
      }),
    ),
  })
}

/** A template as its editor has it — what a change's `base` is made of. */
export function syncTemplate(template: TemplateRecord): SyncTemplate {
  return defined({
    id: template.id,
    name: template.name,
    notes: template.notes,
    deletedAt: template.deletedAt,
    plannedFor: template.plannedFor,
    gym: template.gym,
    exercises: template.exercises.map(syncEntry),
  })
}

/** The same for a workout. */
export function syncWorkout(workout: WorkoutRecord): SyncWorkout {
  return defined({
    id: workout.id,
    name: workout.name,
    date: workout.date,
    notes: workout.notes,
    durationSeconds: workout.durationSeconds,
    gym: workout.gym,
    exercises: workout.exercises.map(syncEntry),
  })
}

/** The same for an own exercise. */
export function syncExercise(exercise: ExerciseRecord): SyncExercise {
  return defined({
    name: exercise.name,
    category: exercise.category,
    muscleGroupNames: exercise.muscleGroupNames,
    secondaryMuscleGroupNames: exercise.secondaryMuscleGroupNames ?? [],
    tracksSets: exercise.tracksSets,
    sides: exercise.sides,
    offersAssistance: exercise.offersAssistance ?? false,
    fields: exercise.fields.map(({ key, label, type }) => ({ key, label, type })),
    restSeconds: exercise.restSeconds,
  })
}

/** A date as the document writes it: to the second, in UTC. */
export function syncDate(date: Date): string {
  return date.toISOString().replace(/\.\d+Z$/, 'Z')
}
