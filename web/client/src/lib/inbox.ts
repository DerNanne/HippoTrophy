import type { BackupFile } from './backup'
import {
  syncExercise, syncFormat, syncTemplate, syncWorkout, type InboxFile, type SyncEntry, type SyncExercise, type SyncOperation,
  type SyncGym, type SyncMachine, type SyncTemplate, type SyncWorkout,
} from './sync'
import { exerciseKey } from './training'
import { mappingOf, merge, movedEntry } from './merging'

/**
 * What the app makes of the inbox, worked out the same way here: the app's
 * `InboxPlanner` (`HippoTrophy/Sync/InboxPlanner.swift`), rule for rule, so
 * the web app can show what its waiting changes will do before the iPhone takes
 * them, and build each new change on the state the ones before leave.
 */

/**
 * What the inbox can change: the templates by id and their order, deleted
 * ones in it too — as the backup lists them — and the trained workouts by id.
 */
export interface InboxState {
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

export function stateOf(file: BackupFile): InboxState {
  const templates = new Map<string, SyncTemplate>()
  const order: string[] = []
  for (const record of file.templates ?? []) {
    const key = idKey(record.id)
    if (templates.has(key)) continue
    templates.set(key, syncTemplate(record))
    order.push(key)
  }
  const workouts = new Map<string, SyncWorkout>()
  for (const record of file.workouts ?? []) {
    const key = idKey(record.id)
    if (!workouts.has(key)) workouts.set(key, syncWorkout(record))
  }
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
  return { templates, order, workouts, exercises, gyms, machines, catalog }
}

/** Two gyms are the same when their machines are, in whatever order — as the app compares them. */
export function sameGym(a: SyncGym | undefined, b: SyncGym | undefined): boolean {
  if (!a || !b) return a === b
  const keys = (g: SyncGym) => g.machines.map(exerciseKey).sort().join('\n')
  return a.name === b.name && keys(a) === keys(b)
}

/** What renaming or deleting a gym does to the templates and workouts at it. */
function regym(state: InboxState, from: string, to: string | undefined) {
  const key = exerciseKey(from)
  const moved = <T extends { gym?: string }>(s: T): T => {
    if (s.gym == null || exerciseKey(s.gym) !== key) return s
    const { gym: _, ...rest } = s
    return (to ? { ...rest, gym: to } : rest) as T
  }
  for (const [id, t] of state.templates) state.templates.set(id, moved(t))
  for (const [id, w] of state.workouts) state.workouts.set(id, moved(w))
}

/** The same for a machine: the entries done at it, and the gyms it stands in. */
function remachine(state: InboxState, from: string, to: string | undefined) {
  const key = exerciseKey(from)
  const moved = (entries: SyncEntry[]) =>
    entries.map((e) => {
      if (e.machine == null || exerciseKey(e.machine) !== key) return e
      const { machine: _, ...rest } = e
      return to ? { ...rest, machine: to } : rest
    })
  for (const [id, t] of state.templates) state.templates.set(id, { ...t, exercises: moved(t.exercises) })
  for (const [id, w] of state.workouts) state.workouts.set(id, { ...w, exercises: moved(w.exercises) })
  for (const [id, g] of state.gyms) {
    state.gyms.set(id, { ...g, machines: g.machines.flatMap((m) => (exerciseKey(m) === key ? (to ? [to] : []) : [m])) })
  }
}

/** Whether a template or workout has an entry of the own exercise of this name. */
export function isInUse(state: InboxState, name: string): boolean {
  const key = exerciseKey(name)
  const entries = [...state.templates.values(), ...state.workouts.values()].flatMap((s) => s.exercises)
  return entries.some((e) => e.catalogKey == null && exerciseKey(e.exercise) === key)
}

/** What renaming an own exercise does to its entries, as the app's editor writes it onto them. */
function renameEntries(state: InboxState, from: string, to: string) {
  const key = exerciseKey(from)
  const renamed = (entries: SyncEntry[]) =>
    entries.map((e) => (e.catalogKey == null && exerciseKey(e.exercise) === key ? { ...e, exercise: to } : e))
  for (const [id, t] of state.templates) state.templates.set(id, { ...t, exercises: renamed(t.exercises) })
  for (const [id, w] of state.workouts) state.workouts.set(id, { ...w, exercises: renamed(w.exercises) })
}

/** What logs a set and how: free to change only while nothing is logged with the exercise. */
export function shapeOf(e: SyncExercise) {
  return { tracksSets: e.tracksSets, sides: e.sides, offersAssistance: e.offersAssistance, fields: e.fields }
}

/** The workouts, newest first. */
export function workoutsByDate(state: InboxState): SyncWorkout[] {
  return [...state.workouts.values()].sort((a, b) => b.date.localeCompare(a.date) || b.id.localeCompare(a.id))
}

export function inOrder(state: InboxState): SyncTemplate[] {
  return state.order.map((id) => state.templates.get(id)).filter((t): t is SyncTemplate => t != null)
}

function copy(state: InboxState): InboxState {
  return {
    templates: new Map(state.templates), order: [...state.order], workouts: new Map(state.workouts),
    exercises: new Map(state.exercises), gyms: new Map(state.gyms), machines: new Map(state.machines), catalog: state.catalog,
  }
}

/** The record's content with its keys sorted: two templates are the same when this is. */
function canonical(value: unknown): string {
  return JSON.stringify(value, (_, v: unknown) => {
    if (v && typeof v === 'object' && !Array.isArray(v)) {
      return Object.fromEntries(
        Object.entries(v as Record<string, unknown>)
          .filter(([, inner]) => inner !== undefined && inner !== null)
          .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)),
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

export type Change =
  | { kind: 'added' | 'changed' | 'trashed' | 'restored' | 'deleted'; name: string }
  | { kind: 'reordered' }
  | { kind: 'workoutAdded' | 'workoutChanged' | 'workoutDeleted'; name: string; date: string }
  | { kind: 'exerciseAdded' | 'exerciseChanged' | 'exerciseDeleted'; name: string }
  | { kind: 'gymAdded' | 'gymChanged' | 'gymDeleted' | 'machineAdded' | 'machineChanged' | 'machineDeleted'; name: string }
  | { kind: 'exerciseMerged'; name: string; into: string }

export type Conflict =
  | { kind: 'changedHere' | 'deletedHere' | 'alreadyHere'; name: string }
  | { kind: 'workoutChangedHere' | 'workoutDeletedHere' | 'workoutAlreadyHere'; name: string; date: string }
  | { kind: 'exerciseChangedHere' | 'exerciseDeletedHere' | 'exerciseNameTaken' | 'exerciseInUse'; name: string }
  | {
      kind: 'gymChangedHere' | 'gymDeletedHere' | 'gymNameTaken' | 'machineChangedHere' | 'machineDeletedHere' | 'machineNameTaken'
      name: string
    }
  | { kind: 'exerciseCannotMerge'; name: string; into: string }

export type Outcome =
  | { kind: 'apply'; changes: Change[] }
  | { kind: 'conflict'; conflict: Conflict }
  | { kind: 'tooNew'; version: number }
  | { kind: 'unreadable' }

export type Content = { ok: true; file: InboxFile } | { ok: false; tooNew?: number }

export interface File {
  name: string
  content: Content
}

export interface Plan {
  outcomes: { name: string; outcome: Outcome }[]
  result: InboxState
}

const operations = [
  'putTemplate', 'deleteTemplate', 'orderTemplates', 'putWorkout', 'deleteWorkout', 'putExercise', 'deleteExercise',
  'putGym', 'deleteGym', 'putMachine', 'deleteMachine', 'mergeExercise',
]

/**
 * A file's text as the app reads it (`InboxFile.read`): nothing half-read, and
 * one of version 1, left before the web app was updated, brought forward.
 */
export function readInboxFile(text: string): Content {
  let raw: unknown
  try {
    raw = JSON.parse(text)
  } catch {
    return { ok: false }
  }
  const version = (raw as { syncFormat?: unknown })?.syncFormat
  if (typeof version !== 'number') return { ok: false }
  if (version !== syncFormat && version !== 1) return version > syncFormat ? { ok: false, tooNew: version } : { ok: false }
  const file = raw as InboxFile
  if (!Array.isArray(file.operations)) return { ok: false }
  const known = file.operations.every((op) => op && operations.includes(op.op))
  if (!known) return { ok: false }
  return { ok: true, file: version === 1 ? fromVersionOne(file) : file }
}

/**
 * Version 1 had an archive: a template kept for good that it put there is
 * simply there, a planned workout is deleted from when the change was made (the
 * app's `InboxFileV1`).
 */
function fromVersionOne(file: InboxFile): InboxFile {
  const brought = ({ archived, ...template }: SyncTemplate & { archived?: boolean }): SyncTemplate =>
    archived && template.plannedFor ? { ...template, deletedAt: file.createdAt } : template
  return {
    ...file,
    syncFormat,
    operations: file.operations.map((operation): SyncOperation => {
      switch (operation.op) {
        case 'putTemplate': return { ...operation, template: brought(operation.template), ...(operation.base && { base: brought(operation.base) }) }
        case 'deleteTemplate': return { ...operation, base: brought(operation.base) }
        default: return operation
      }
    }),
  }
}

/** The files in their order — by name, which is by time — each on the state the ones before left. */
export function plan(files: File[], on: InboxState): Plan {
  let state = on
  const outcomes: Plan['outcomes'] = []
  for (const file of [...files].sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))) {
    if (!file.content.ok) {
      outcomes.push({ name: file.name, outcome: file.content.tooNew != null ? { kind: 'tooNew', version: file.content.tooNew } : { kind: 'unreadable' } })
      continue
    }
    const trial = copy(state)
    const applied = apply(file.content.file.operations, trial)
    if ('conflict' in applied) {
      outcomes.push({ name: file.name, outcome: { kind: 'conflict', conflict: applied.conflict } })
    } else {
      state = trial
      outcomes.push({ name: file.name, outcome: { kind: 'apply', changes: applied.changes } })
    }
  }
  return { outcomes, result: state }
}

function apply(operations: SyncOperation[], state: InboxState): { changes: Change[] } | { conflict: Conflict } {
  const changes: Change[] = []
  for (const operation of operations) {
    switch (operation.op) {
      case 'putTemplate': {
        const id = idKey(operation.template.id)
        const current = state.templates.get(id)
        const wanted = { ...operation.template, id }
        if (same(current, wanted)) continue // already so: a file applied twice changes nothing
        if (!operation.base) {
          if (current) return { conflict: { kind: 'alreadyHere', name: wanted.name } }
          state.templates.set(id, wanted)
          state.order.unshift(id)
          changes.push({ kind: 'added', name: wanted.name })
          continue
        }
        if (!current) return { conflict: { kind: 'deletedHere', name: operation.base.name } }
        if (!same(current, operation.base)) return { conflict: { kind: 'changedHere', name: current.name } }
        state.templates.set(id, wanted)
        changes.push(change(current, wanted))
        break
      }
      case 'deleteTemplate': {
        const id = idKey(operation.id)
        const current = state.templates.get(id)
        if (!current) continue // gone already
        if (!same(current, operation.base)) return { conflict: { kind: 'changedHere', name: current.name } }
        state.templates.delete(id)
        state.order = state.order.filter((other) => other !== id)
        changes.push({ kind: 'deleted', name: current.name })
        break
      }
      case 'putWorkout': {
        const id = idKey(operation.workout.id)
        const current = state.workouts.get(id)
        const wanted = { ...operation.workout, id }
        if (same(current, wanted)) continue
        if (!operation.base) {
          if (current) return { conflict: { kind: 'workoutAlreadyHere', name: wanted.name, date: wanted.date } }
          state.workouts.set(id, wanted)
          changes.push({ kind: 'workoutAdded', name: wanted.name, date: wanted.date })
          continue
        }
        if (!current) return { conflict: { kind: 'workoutDeletedHere', name: operation.base.name, date: operation.base.date } }
        if (!same(current, operation.base)) return { conflict: { kind: 'workoutChangedHere', name: current.name, date: current.date } }
        state.workouts.set(id, wanted)
        changes.push({ kind: 'workoutChanged', name: wanted.name, date: wanted.date })
        break
      }
      case 'deleteWorkout': {
        const id = idKey(operation.id)
        const current = state.workouts.get(id)
        if (!current) continue
        if (!same(current, operation.base)) return { conflict: { kind: 'workoutChangedHere', name: current.name, date: current.date } }
        state.workouts.delete(id)
        changes.push({ kind: 'workoutDeleted', name: current.name, date: current.date })
        break
      }
      case 'putExercise': {
        const { exercise, base } = operation
        const key = exerciseKey(exercise.name)
        if (!base) {
          const current = state.exercises.get(key)
          if (current) {
            if (same(current, exercise)) continue
            return { conflict: { kind: 'exerciseNameTaken', name: exercise.name } }
          }
          state.exercises.set(key, exercise)
          changes.push({ kind: 'exerciseAdded', name: exercise.name })
          continue
        }
        const baseKey = exerciseKey(base.name)
        const current = state.exercises.get(baseKey)
        if (!current) {
          // Renamed already: a file taken twice.
          if (same(state.exercises.get(key), exercise)) continue
          return { conflict: { kind: 'exerciseDeletedHere', name: base.name } }
        }
        if (same(current, exercise)) continue
        if (!same(current, base)) return { conflict: { kind: 'exerciseChangedHere', name: current.name } }
        if (key !== baseKey && state.exercises.has(key)) return { conflict: { kind: 'exerciseNameTaken', name: exercise.name } }
        if (!same(shapeOf(exercise), shapeOf(base)) && isInUse(state, base.name)) {
          return { conflict: { kind: 'exerciseInUse', name: base.name } }
        }
        state.exercises.delete(baseKey)
        state.exercises.set(key, exercise)
        if (exercise.name !== base.name) renameEntries(state, base.name, exercise.name)
        changes.push({ kind: 'exerciseChanged', name: exercise.name })
        break
      }
      case 'deleteExercise': {
        const key = exerciseKey(operation.base.name)
        const current = state.exercises.get(key)
        if (!current) continue
        if (!same(current, operation.base)) return { conflict: { kind: 'exerciseChangedHere', name: current.name } }
        state.exercises.delete(key)
        changes.push({ kind: 'exerciseDeleted', name: operation.base.name })
        break
      }
      case 'putGym': {
        const { gym, base } = operation
        const missing = gym.machines.find((m) => !state.machines.has(exerciseKey(m)))
        if (missing) return { conflict: { kind: 'machineDeletedHere', name: missing } }
        const key = exerciseKey(gym.name)
        if (!base) {
          const current = state.gyms.get(key)
          if (current) {
            if (sameGym(current, gym)) continue
            return { conflict: { kind: 'gymNameTaken', name: gym.name } }
          }
          state.gyms.set(key, gym)
          changes.push({ kind: 'gymAdded', name: gym.name })
          continue
        }
        const baseKey = exerciseKey(base.name)
        const current = state.gyms.get(baseKey)
        if (!current) {
          if (sameGym(state.gyms.get(key), gym)) continue
          return { conflict: { kind: 'gymDeletedHere', name: base.name } }
        }
        if (sameGym(current, gym)) continue
        if (!sameGym(current, base)) return { conflict: { kind: 'gymChangedHere', name: current.name } }
        if (key !== baseKey && state.gyms.has(key)) return { conflict: { kind: 'gymNameTaken', name: gym.name } }
        state.gyms.delete(baseKey)
        state.gyms.set(key, gym)
        if (gym.name !== base.name) regym(state, base.name, gym.name)
        changes.push({ kind: 'gymChanged', name: gym.name })
        break
      }
      case 'deleteGym': {
        const key = exerciseKey(operation.base.name)
        const current = state.gyms.get(key)
        if (!current) continue
        if (!sameGym(current, operation.base)) return { conflict: { kind: 'gymChangedHere', name: current.name } }
        state.gyms.delete(key)
        regym(state, operation.base.name, undefined)
        changes.push({ kind: 'gymDeleted', name: operation.base.name })
        break
      }
      case 'putMachine': {
        const { machine, base } = operation
        const key = exerciseKey(machine.name)
        if (!base) {
          const current = state.machines.get(key)
          if (current) {
            if (same(current, machine)) continue
            return { conflict: { kind: 'machineNameTaken', name: machine.name } }
          }
          state.machines.set(key, machine)
          changes.push({ kind: 'machineAdded', name: machine.name })
          continue
        }
        const baseKey = exerciseKey(base.name)
        const current = state.machines.get(baseKey)
        if (!current) {
          if (same(state.machines.get(key), machine)) continue
          return { conflict: { kind: 'machineDeletedHere', name: base.name } }
        }
        if (same(current, machine)) continue
        if (!same(current, base)) return { conflict: { kind: 'machineChangedHere', name: current.name } }
        if (key !== baseKey && state.machines.has(key)) return { conflict: { kind: 'machineNameTaken', name: machine.name } }
        state.machines.delete(baseKey)
        state.machines.set(key, machine)
        remachine(state, base.name, machine.name)
        changes.push({ kind: 'machineChanged', name: machine.name })
        break
      }
      case 'deleteMachine': {
        const key = exerciseKey(operation.base.name)
        const current = state.machines.get(key)
        if (!current) continue
        if (!same(current, operation.base)) return { conflict: { kind: 'machineChangedHere', name: current.name } }
        state.machines.delete(key)
        remachine(state, operation.base.name, undefined)
        changes.push({ kind: 'machineDeleted', name: operation.base.name })
        break
      }
      case 'mergeExercise': {
        const { base, into } = operation
        const sourceKey = exerciseKey(base.name)
        const source = state.exercises.get(sourceKey)
        if (!source) {
          // Merged already — or deleted on the iPhone with nothing logged, which comes to the same.
          if (!isInUse(state, base.name)) continue
          return { conflict: { kind: 'exerciseDeletedHere', name: base.name } }
        }
        if (!same(source, base)) return { conflict: { kind: 'exerciseChangedHere', name: source.name } }
        const targetKey = into.catalogKey == null ? exerciseKey(into.exercise.name) : undefined
        const target = into.catalogKey != null ? state.catalog.get(into.catalogKey) : state.exercises.get(targetKey!)
        if (!target) return { conflict: { kind: 'exerciseDeletedHere', name: into.exercise.name } }
        if (!same(target, into.exercise)) return { conflict: { kind: 'exerciseChangedHere', name: target.name } }
        const result = targetKey === sourceKey ? undefined : merge(source, target, mappingOf(operation.fields), into.catalogKey != null)
        if (!result || 'problem' in result) return { conflict: { kind: 'exerciseCannotMerge', name: base.name, into: target.name } }
        state.exercises.delete(sourceKey)
        if (targetKey) state.exercises.set(targetKey, result.merged.exercise)
        const moved = (entries: SyncEntry[]) =>
          entries.map((e) => (e.catalogKey == null && exerciseKey(e.exercise) === sourceKey ? movedEntry(e, target.name, into.catalogKey, result.merged) : e))
        for (const [id, t] of state.templates) state.templates.set(id, { ...t, exercises: moved(t.exercises) })
        for (const [id, w] of state.workouts) state.workouts.set(id, { ...w, exercises: moved(w.exercises) })
        changes.push({ kind: 'exerciseMerged', name: source.name, into: target.name })
        break
      }
      case 'orderTemplates': {
        // The order the web app gave for the templates it knew; one made on the
        // iPhone since stays in front, as a new template stands first.
        const ids = operation.ids.map(idKey)
        const known = ids.filter((id) => state.templates.has(id))
        const unknown = state.order.filter((id) => !ids.includes(id))
        const order = [...unknown, ...known]
        if (order.join() !== state.order.join()) {
          state.order = order
          changes.push({ kind: 'reordered' })
        }
        break
      }
    }
  }
  return { changes }
}

/**
 * Going to Recently Deleted and back is a change like any other, but says
 * itself. Restoring may give a planned workout a new day with it.
 */
function change(old: SyncTemplate, next: SyncTemplate): Change {
  if (!old.deletedAt !== !next.deletedAt) {
    const plannedFor = next.deletedAt ? next.plannedFor : old.plannedFor
    if (same({ ...next, deletedAt: old.deletedAt, plannedFor }, old)) {
      return { kind: next.deletedAt ? 'trashed' : 'restored', name: next.name }
    }
  }
  return { kind: 'changed', name: next.name }
}

export function changeText(change: Change): string {
  switch (change.kind) {
    case 'added': return `${change.name} added`
    case 'changed': return `${change.name} changed`
    case 'trashed': return `${change.name} deleted`
    case 'restored': return `${change.name} restored`
    case 'deleted': return `${change.name} deleted for good`
    case 'reordered': return 'templates reordered'
    case 'workoutAdded': return `${workoutLabel(change.name, change.date)} added`
    case 'workoutChanged': return `${workoutLabel(change.name, change.date)} changed`
    case 'workoutDeleted': return `${workoutLabel(change.name, change.date)} deleted`
    case 'exerciseAdded': return `exercise ${change.name} added`
    case 'exerciseChanged': return `exercise ${change.name} changed`
    case 'exerciseDeleted': return `exercise ${change.name} deleted`
    case 'gymAdded': return `gym ${change.name} added`
    case 'gymChanged': return `gym ${change.name} changed`
    case 'gymDeleted': return `gym ${change.name} deleted`
    case 'machineAdded': return `machine ${change.name} added`
    case 'machineChanged': return `machine ${change.name} changed`
    case 'machineDeleted': return `machine ${change.name} deleted`
    case 'exerciseMerged': return `exercise ${change.name} merged into ${change.into}`
  }
}

/** A workout as a line names it, as the app does: "Push of Nov 13", or "the workout of Nov 13". */
export function workoutLabel(name: string, date: string): string {
  const day = new Date(date).toLocaleDateString(undefined, { month: 'short', day: 'numeric' })
  return name.trim() ? `${name.trim()} of ${day}` : `the workout of ${day}`
}

/** With its first letter up, for the start of a line. */
export function capitalized(text: string): string {
  return text.charAt(0).toUpperCase() + text.slice(1)
}

export function conflictText(conflict: Conflict): string {
  switch (conflict.kind) {
    case 'changedHere': return `${conflict.name} was changed on the iPhone in the meantime`
    case 'deletedHere': return `${conflict.name} was deleted on the iPhone in the meantime`
    case 'alreadyHere': return `${conflict.name} is on the iPhone already as another template`
    case 'workoutChangedHere': return `${workoutLabel(conflict.name, conflict.date)} was changed on the iPhone in the meantime`
    case 'workoutDeletedHere': return `${workoutLabel(conflict.name, conflict.date)} was deleted on the iPhone in the meantime`
    case 'workoutAlreadyHere': return `${workoutLabel(conflict.name, conflict.date)} is on the iPhone already as another workout`
    case 'exerciseChangedHere': return `exercise ${conflict.name} was changed on the iPhone in the meantime`
    case 'exerciseDeletedHere': return `exercise ${conflict.name} was deleted on the iPhone in the meantime`
    case 'exerciseNameTaken': return `an exercise named ${conflict.name} is on the iPhone already`
    case 'exerciseInUse': return `${conflict.name} has sets logged on the iPhone now; how it logs them changes there`
    case 'gymChangedHere': return `gym ${conflict.name} was changed on the iPhone in the meantime`
    case 'gymDeletedHere': return `gym ${conflict.name} was deleted on the iPhone in the meantime`
    case 'gymNameTaken': return `a gym named ${conflict.name} is on the iPhone already`
    case 'machineChangedHere': return `machine ${conflict.name} was changed on the iPhone in the meantime`
    case 'machineDeletedHere': return `machine ${conflict.name} was deleted on the iPhone in the meantime`
    case 'machineNameTaken': return `a machine named ${conflict.name} is on the iPhone already`
    case 'exerciseCannotMerge': return `${conflict.name} cannot be merged into ${conflict.into}`
  }
}

/** What a file asks for, in words, without a state to measure it by. */
export function operationText(operation: SyncOperation): string {
  switch (operation.op) {
    case 'putTemplate':
      if (!operation.base) return `add ${operation.template.name}`
      if (!operation.base.deletedAt !== !operation.template.deletedAt) {
        return `${operation.template.deletedAt ? 'delete' : 'restore'} ${operation.template.name}`
      }
      return `change ${operation.template.name}`
    case 'deleteTemplate': return `delete ${operation.base.name} for good`
    case 'orderTemplates': return 'reorder the templates'
    case 'putWorkout': return `${operation.base ? 'change' : 'add'} ${workoutLabel(operation.workout.name, operation.workout.date)}`
    case 'deleteWorkout': return `delete ${workoutLabel(operation.base.name, operation.base.date)}`
    case 'putExercise': return `${operation.base ? 'change' : 'add'} exercise ${operation.exercise.name}`
    case 'deleteExercise': return `delete exercise ${operation.base.name}`
    case 'putGym': return `${operation.base ? 'change' : 'add'} gym ${operation.gym.name}`
    case 'deleteGym': return `delete gym ${operation.base.name}`
    case 'putMachine': return `${operation.base ? 'change' : 'add'} machine ${operation.machine.name}`
    case 'deleteMachine': return `delete machine ${operation.base.name}`
    case 'mergeExercise': return `merge exercise ${operation.base.name} into ${operation.into.exercise.name}`
  }
}

/**
 * The same wishes again, on the state there is now: for "apply mine anyway".
 * Each change gets the template as it is now for its base, so it writes over
 * what was changed on the iPhone; one whose template was deleted there comes
 * back as new, and a delete of what is gone already falls away.
 */
export function rebased(operations: SyncOperation[], on: InboxState): SyncOperation[] {
  return operations.flatMap((operation): SyncOperation[] => {
    switch (operation.op) {
      case 'putTemplate': {
        const base = on.templates.get(idKey(operation.template.id))
        return [base ? { op: 'putTemplate', template: operation.template, base } : { op: 'putTemplate', template: operation.template }]
      }
      case 'deleteTemplate': {
        const base = on.templates.get(idKey(operation.id))
        return base ? [{ op: 'deleteTemplate', id: operation.id, base }] : []
      }
      case 'orderTemplates':
        return [operation]
      case 'putWorkout': {
        const base = on.workouts.get(idKey(operation.workout.id))
        return [base ? { op: 'putWorkout', workout: operation.workout, base } : { op: 'putWorkout', workout: operation.workout }]
      }
      case 'deleteWorkout': {
        const base = on.workouts.get(idKey(operation.id))
        return base ? [{ op: 'deleteWorkout', id: operation.id, base }] : []
      }
      case 'putExercise': {
        // Over the one of the old name, or of the new one if that is gone;
        // brought back as new if neither is there.
        const base = on.exercises.get(exerciseKey((operation.base ?? operation.exercise).name)) ?? on.exercises.get(exerciseKey(operation.exercise.name))
        return [base ? { op: 'putExercise', exercise: operation.exercise, base } : { op: 'putExercise', exercise: operation.exercise }]
      }
      case 'deleteExercise': {
        const base = on.exercises.get(exerciseKey(operation.base.name))
        return base ? [{ op: 'deleteExercise', base }] : []
      }
      case 'putGym': {
        const base = on.gyms.get(exerciseKey((operation.base ?? operation.gym).name)) ?? on.gyms.get(exerciseKey(operation.gym.name))
        return [base ? { op: 'putGym', gym: operation.gym, base } : { op: 'putGym', gym: operation.gym }]
      }
      case 'deleteGym': {
        const base = on.gyms.get(exerciseKey(operation.base.name))
        return base ? [{ op: 'deleteGym', base }] : []
      }
      case 'putMachine': {
        const base = on.machines.get(exerciseKey((operation.base ?? operation.machine).name)) ?? on.machines.get(exerciseKey(operation.machine.name))
        return [base ? { op: 'putMachine', machine: operation.machine, base } : { op: 'putMachine', machine: operation.machine }]
      }
      case 'deleteMachine': {
        const base = on.machines.get(exerciseKey(operation.base.name))
        return base ? [{ op: 'deleteMachine', base }] : []
      }
      case 'mergeExercise': {
        // Both as they are now; gone either one, there is nothing to merge.
        // A mapping that no longer fits waits again, as cannot-merge.
        const base = on.exercises.get(exerciseKey(operation.base.name))
        const { catalogKey } = operation.into
        const target = catalogKey != null ? on.catalog.get(catalogKey) : on.exercises.get(exerciseKey(operation.into.exercise.name))
        if (!base || !target) return []
        return [{ ...operation, base, into: catalogKey != null ? { catalogKey, exercise: target } : { exercise: target } }]
      }
    }
  })
}

/** The ids of the templates and workouts the plan leaves different from `before`, and whether it moved the templates. */
export function touched(before: InboxState, after: InboxState): {
  ids: Set<string>; workouts: Set<string>; exercises: Set<string>; gyms: Set<string>; machines: Set<string>; reordered: boolean
} {
  const differ = <T extends object>(a: Map<string, T>, b: Map<string, T>) =>
    new Set([...new Set([...a.keys(), ...b.keys()])].filter((id) => !same(a.get(id), b.get(id))))
  const kept = (order: string[], other: InboxState) => order.filter((id) => other.templates.has(id)).join()
  return {
    ids: differ(before.templates, after.templates),
    workouts: differ(before.workouts, after.workouts),
    exercises: differ(before.exercises, after.exercises),
    gyms: new Set([...new Set([...before.gyms.keys(), ...after.gyms.keys()])].filter((id) => !sameGym(before.gyms.get(id), after.gyms.get(id)))),
    machines: differ(before.machines, after.machines),
    reordered: kept(before.order, after) !== kept(after.order, before),
  }
}

/**
 * The backup as the iPhone will have it once what waits is taken: its
 * templates and workouts from the state, the rest as it is. What the pages
 * show, so a change saved here shows at once.
 */
export function applied(file: BackupFile, state: InboxState): BackupFile {
  // Catalog exercises as they are; own ones as the state has them, with
  // their photo where nothing about them changed.
  const own = (file.exercises ?? []).filter((e) => e.catalogKey == null)
  const exercises = [
    ...(file.exercises ?? []).filter((e) => e.catalogKey != null),
    ...[...state.exercises.values()].map((e) => {
      const kept = own.find((r) => same(syncExercise(r), e))
      return kept ?? { ...e }
    }),
  ]
  // What was measured is not in the state, as nobody changes it; the app
  // keeps it with the workout, so it is shown with the changed one too.
  const measured = new Map((file.workouts ?? []).map((w) => [idKey(w.id), w]))
  const workouts = [...state.workouts.values()].map((w) => {
    const { heartRate, energy, healthImport } = measured.get(idKey(w.id)) ?? {}
    return { ...w, heartRate, energy, healthImport }
  })
  const machines = [...state.machines.values()].map((m) => (file.machines ?? []).find((r) => r.name === m.name) ?? { ...m })
  return {
    ...file, templates: inOrder(state), workouts, exercises,
    gyms: [...state.gyms.values()], machines,
  }
}
