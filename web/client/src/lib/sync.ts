import type { EntryRecord, ExerciseRecord, TemplateRecord, WorkoutRecord } from './backup'

/** A gym and the names of the machines standing in it. */
export interface SyncGym {
  name: string
  machines: string[]
}

/** A machine, without its photo, which stays the iPhone's. */
export interface SyncMachine {
  name: string
}

/**
 * The sync format, version 2: what the web app sends the app — changes, not a
 * backup. Described in the app's repository
 * (`HippoTrophy/Sync/SyncFormat.swift`); kept apart from the backup format
 * on purpose, so the two change apart.
 *
 * One file in `HippoTrophy/inbox/` is one save here, applied by the app
 * whole or not at all. Each change carries the record as the web app saw it
 * (`base`); the app applies it only while its record is still that, and
 * otherwise moves the file to `inbox/conflicts/`.
 *
 * Version 2 gives templates a trash, `deletedAt`, in place of the archive.
 */
export const syncFormat = 2

export interface SyncValue {
  key: string
  label: string
  type: string
  text?: string
  number?: number
}

export interface SyncSet {
  /** Which set of the document it is; for the page alone, never sent to the inbox. */
  id?: string
  side: string
  effort?: number
  supersetPosition?: number
  sideOrder?: number
  done: boolean
  values: SyncValue[]
}

export interface SyncEntry {
  /** Which entry of the document it is, and which own exercise that is of; for the page alone, as with a set. */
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
  gym?: string
  exercises: SyncEntry[]
}

export interface SyncField {
  key: string
  label: string
  type: string
}

/** One of the user's own exercises, without its photo, which stays the iPhone's. */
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
}

/** What an own exercise is merged into: another own one, or the catalog's under `catalogKey`; `exercise` as the web app saw it. */
export interface SyncMergeTarget {
  catalogKey?: string
  exercise: SyncExercise
}

/** Where one field's values go: a target field of the same type (`to`), or, without `to`, onto the target as a new field. */
export interface SyncFieldMove {
  from: string
  to?: string
}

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

export interface InboxFile {
  syncFormat: number
  createdAt: string
  operations: SyncOperation[]
}

/** Only the keys that are set: the app writes an absent value as no key at all. */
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

/** A backup's template as the sync format carries it — what a change's `base` is made of. */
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

/** A backup's workout as the sync format carries it. */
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

/** A backup's own exercise as the sync format carries it. */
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

/** A date as the format writes it: to the second, in UTC. */
export function syncDate(date: Date): string {
  return date.toISOString().replace(/\.\d+Z$/, 'Z')
}

/** What the page knows of an entry or a set and the format does not. */
function withoutIds(key: string, value: unknown): unknown {
  if (key !== 'exercises' && key !== 'sets') return value
  return (value as (SyncEntry | SyncSet)[]).map(({ id: _, ...rest }) => {
    if ('own' in rest) delete rest.own
    return rest
  })
}

/** A file for the inbox: named by the time it was made, so the app takes them in order. */
export function inboxFile(operations: SyncOperation[], now = new Date()): { name: string; body: string } {
  const stamp = syncDate(now)
  const file: InboxFile = { syncFormat, createdAt: stamp, operations }
  const id = crypto.randomUUID().slice(0, 8)
  return { name: `${stamp.replace(/:/g, '-')}-${id}.json`, body: JSON.stringify(file, withoutIds) }
}
