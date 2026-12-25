import { readFileSync } from 'node:fs'
import { backupView } from '../src/lib/backupView'
import { contentsOf } from '../src/lib/contents'
import { documentFormat, type SyncDocument } from '../src/lib/document'
import type { SyncFieldMove, SyncOperation } from '../src/lib/sync'
import { exerciseKey } from '../src/lib/training'

/** The document the app reads from the store behind `coverage-backup.json`: with everything the app knows. */
export const sample = () => JSON.parse(readFileSync(new URL('../../../export/coverage-document.json', import.meta.url), 'utf8')) as SyncDocument

export type Merge = Extract<SyncOperation, { op: 'mergeExercise' }>

/** What the app did in `coverage-document-merges.json`: two exercises by name, and what of the document is another then. */
interface AppMerge extends Pick<SyncDocument, 'exercises' | 'templates' | 'workouts'> {
  source: string
  target: string
  catalogKey?: string
  fields: SyncFieldMove[]
}

/** The merges the app made of the sample, each with the change the page would save for it. */
export function merges(): (AppMerge & { operation: Merge })[] {
  const cases = JSON.parse(readFileSync(new URL('../../../export/coverage-document-merges.json', import.meta.url), 'utf8')) as AppMerge[]
  const { exercises, catalog } = contentsOf(backupView(sample()))
  return cases.map((merge) => {
    const { catalogKey, fields } = merge
    const target = catalogKey === undefined ? exercises.get(exerciseKey(merge.target))! : catalog.get(catalogKey)!
    const into = { ...(catalogKey !== undefined && { catalogKey }), exercise: target }
    return { ...merge, operation: { op: 'mergeExercise', base: exercises.get(exerciseKey(merge.source))!, into, fields } }
  })
}

export const emptyDocument = (): SyncDocument => ({
  syncFormat: documentFormat,
  exercises: {}, machines: {}, gyms: {}, templates: {}, templateOrder: [], workouts: {}, measurements: {},
  catalog: { writtenByBuild: 1, exercises: {} }, catalogSettings: {},
  redirects: { exercises: {}, gyms: {}, machines: {} },
  stamps: { exercises: {}, machines: {}, gyms: {}, templates: {}, workouts: {}, measurements: {}, catalogSettings: {} },
  writes: {},
})

/** The same without its photos, whose bytes are not here: the server takes no document that names what it lacks. */
export function withoutPhotos(document: SyncDocument): SyncDocument {
  const strip = <T extends { photo?: unknown }>(table: Record<string, T>) =>
    Object.fromEntries(Object.entries(table).map(([id, { photo: _, ...record }]) => [id, record as T]))
  return {
    ...document,
    exercises: strip(document.exercises), machines: strip(document.machines), catalogSettings: strip(document.catalogSettings),
  }
}

/**
 * A document without what an import or two devices would number at random:
 * records called by their name, entries, sets and supersets by where they
 * stand. Two that say the same are the same then.
 */
export function byNames(document: SyncDocument): unknown {
  const named = (table: Record<string, { name: string }>, id: string | undefined) => (id === undefined ? undefined : (table[id]?.name ?? 'gone'))
  const table = <T extends { name: string }, R>(records: Record<string, T>, as: (record: T) => R) =>
    Object.fromEntries(Object.values(records).map((record) => [record.name, as(record)]))
  const session = <T extends { gym?: string; exercises: SyncDocument['workouts'][string]['exercises'] }>(record: T) => {
    const supersets = [...new Set(record.exercises.flatMap((entry) => entry.superset ?? []))]
    return {
      ...record,
      gym: named(document.gyms, record.gym),
      exercises: record.exercises.map(({ id: _, ...entry }) => ({
        ...entry,
        exercise: entry.exercise.own === undefined ? entry.exercise : { own: named(document.exercises, entry.exercise.own) },
        superset: entry.superset === undefined ? undefined : supersets.indexOf(entry.superset),
        machine: named(document.machines, entry.machine),
        sets: entry.sets.map(({ id: _, ...set }) => set),
      })),
    }
  }
  const sessions = <T extends Parameters<typeof session>[0]>(records: Record<string, T>) =>
    Object.fromEntries(Object.entries(records).map(([id, record]) => [id, session(record)]))
  return JSON.parse(JSON.stringify({
    exercises: table(document.exercises, (exercise) => exercise),
    machines: table(document.machines, (machine) => machine),
    gyms: table(document.gyms, (gym) => ({ ...gym, machines: gym.machines.map((id) => named(document.machines, id)).sort() })),
    templates: sessions(document.templates), templateOrder: document.templateOrder, workouts: sessions(document.workouts),
    measurements: document.measurements, catalogSettings: document.catalogSettings, redirects: document.redirects,
  }))
}
