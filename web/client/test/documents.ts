import { readFileSync } from 'node:fs'
import { documentFormat, type SyncDocument } from '../src/lib/document'

/** The document the app reads from the store behind `coverage-backup.json`: with everything the app knows. */
export const sample = () => JSON.parse(readFileSync(new URL('../../../export/coverage-document.json', import.meta.url), 'utf8')) as SyncDocument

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
