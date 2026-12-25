import type { BackupFile } from './backup'
import {
  syncExercise, syncTemplate, syncWorkout, type SyncExercise, type SyncGym, type SyncMachine, type SyncTemplate, type SyncWorkout,
} from './sync'
import { exerciseKey } from './training'

/**
 * What there is to change, looked up the way the editors ask for it: the
 * templates by id and their order, deleted ones in it too, the trained
 * workouts by id, the rest by name. A change is made on the record in here.
 */
export interface Contents {
  templates: Map<string, SyncTemplate>
  order: string[]
  workouts: Map<string, SyncWorkout>
  /** The user's own exercises by `exerciseKey` of their name: one name is one own exercise. */
  exercises: Map<string, SyncExercise>
  /** Gyms and machines the same way, by name. */
  gyms: Map<string, SyncGym>
  machines: Map<string, SyncMachine>
  /** The catalog exercises by catalog key: what an own exercise can be merged into. Nothing here changes them. */
  catalog: Map<string, SyncExercise>
}

/** Ids compare as UUIDs do in the app: case does not matter. */
export function idKey(id: string): string {
  return id.toUpperCase()
}

export function contentsOf(file: BackupFile): Contents {
  const templates = new Map((file.templates ?? []).map((record) => [idKey(record.id), syncTemplate(record)]))
  const workouts = new Map((file.workouts ?? []).map((record) => [idKey(record.id), syncWorkout(record)]))
  const exercises = new Map<string, SyncExercise>()
  for (const record of file.exercises ?? []) {
    if (record.catalogKey == null && !exercises.has(exerciseKey(record.name))) exercises.set(exerciseKey(record.name), syncExercise(record))
  }
  const gyms = new Map<string, SyncGym>()
  for (const g of file.gyms ?? []) if (!gyms.has(exerciseKey(g.name))) gyms.set(exerciseKey(g.name), { name: g.name, machines: [...g.machines] })
  const machines = new Map<string, SyncMachine>()
  for (const m of file.machines ?? []) if (!machines.has(exerciseKey(m.name))) machines.set(exerciseKey(m.name), { name: m.name })
  const catalog = new Map<string, SyncExercise>()
  for (const record of file.exercises ?? []) {
    if (record.catalogKey != null && !catalog.has(record.catalogKey)) catalog.set(record.catalogKey, syncExercise(record))
  }
  return { templates, order: [...templates.keys()], workouts, exercises, gyms, machines, catalog }
}

/** Two gyms are the same when their machines are, in whatever order — as the app compares them. */
export function sameGym(a: SyncGym | undefined, b: SyncGym | undefined): boolean {
  if (!a || !b) return a === b
  const keys = (g: SyncGym) => g.machines.map(exerciseKey).sort().join('\n')
  return a.name === b.name && keys(a) === keys(b)
}

/** Whether a template or workout has an entry of the own exercise of this name. */
export function isInUse(contents: Contents, name: string): boolean {
  const key = exerciseKey(name)
  const entries = [...contents.templates.values(), ...contents.workouts.values()].flatMap((s) => s.exercises)
  return entries.some((e) => e.catalogKey == null && exerciseKey(e.exercise) === key)
}

/** What logs a set and how: free to change only while nothing is logged with the exercise. */
export function shapeOf(e: SyncExercise) {
  return { tracksSets: e.tracksSets, sides: e.sides, offersAssistance: e.offersAssistance, fields: e.fields }
}

export function inOrder(contents: Contents): SyncTemplate[] {
  return contents.order.map((id) => contents.templates.get(id)).filter((t): t is SyncTemplate => t != null)
}

/** The record's content with its keys sorted: two templates are the same when this is. */
function canonical(value: unknown): string {
  return JSON.stringify(value, (_, v: unknown) => {
    if (v && typeof v === 'object' && !Array.isArray(v)) {
      return Object.fromEntries(
        Object.entries(v as Record<string, unknown>).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)),
      )
    }
    return v
  })
}

export function same<T extends object>(a: T | undefined, b: T | undefined): boolean {
  if (!a || !b) return a === b
  const id = (v: T) => ('id' in v && typeof v.id === 'string' ? { ...v, id: idKey(v.id) } : v)
  return canonical(id(a)) === canonical(id(b))
}

/** A workout as a line names it, as the app does: "Push of Nov 13", or "the workout of Nov 13". */
export function workoutLabel(name: string, date: string): string {
  const day = new Date(date).toLocaleDateString(undefined, { month: 'short', day: 'numeric' })
  return name.trim() ? `${name.trim()} of ${day}` : `the workout of ${day}`
}
