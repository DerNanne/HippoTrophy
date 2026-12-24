import { gunzipSync, strFromU8 } from 'fflate'
import type { EnergyRecord, HeartRateRecord } from './backup'

/**
 * The document: everything one person's devices share, as one file on the
 * server — sync format 3, described in the app's code
 * (`HippoTrophy/Sync/SyncDocument.swift`). Unlike a backup it mirrors the
 * iPhone's store: records stand in tables under the ids the store has for
 * them and name each other by id.
 *
 * As everybody writes it: ids in lower case, moments in UTC to the second
 * (`2026-12-14T08:00:00Z`), a planned day as a day (`2026-12-16`), nothing
 * written for what is not there.
 */
export const documentFormat = 3

/**
 * The formats this build reads. The build writes them into `web-app.json`
 * beside the page, and the server passes them on under `/api/version`, for an
 * iPhone to see whether the web app here would still read what it is about
 * to write. One format so far; the ones that follow go on reading 3.
 */
export const readableFormats = { min: 3, max: documentFormat }

export interface SyncDocument {
  syncFormat: number
  /** The user's own exercises; catalog exercises are in `catalog`. */
  exercises: Record<string, Exercise>
  machines: Record<string, Machine>
  gyms: Record<string, Gym>
  /** Those in Recently Deleted too. */
  templates: Record<string, Template>
  /** The templates on the shelf, in their order; none that is deleted. */
  templateOrder: string[]
  workouts: Record<string, Workout>
  /** Heart rate and calories by workout, apart from the workout. */
  measurements: Record<string, Measurements>
  catalog: Catalog
  /** What the user set on a catalog exercise, by catalog key. */
  catalogSettings: Record<string, CatalogSetting>
  redirects: Redirects
  stamps: Stamps
  /**
   * The last write of each device that got here, as the device named it, by
   * the device's id: whose answer was lost sees by it that the write is in.
   */
  writes: Record<string, string>
}

export interface Field {
  key: string
  label: string
  type: string
}

/** A photo by the SHA-256 of its bytes, in lower-case hex. */
export interface Photo {
  hash: string
  /** Absent for the middle, unzoomed. */
  framing?: { x: number; y: number; zoom: number }
}

export interface Exercise {
  name: string
  category: string
  muscleGroupNames: string[]
  secondaryMuscleGroupNames: string[]
  tracksSets: boolean
  sides: string
  offersAssistance: boolean
  fields: Field[]
  /** Absent while it follows the setting; 0 for no rest timer. */
  restSeconds?: number
  photo?: Photo
}

export interface Machine {
  name: string
  photo?: Photo
}

export interface Gym {
  name: string
  /** Ids of the machines standing in it, sorted. */
  machines: string[]
}

export interface Template {
  name: string
  notes: string
  gym?: string
  /** A day, `2026-12-16`; on a planned workout only. */
  plannedFor?: string
  deletedAt?: string
  exercises: Entry[]
}

export interface Workout {
  name: string
  date: string
  notes: string
  durationSeconds?: number
  gym?: string
  healthImport?: HealthImport
  exercises: Entry[]
}

export interface HealthImport {
  createdWorkout: boolean
  entries: {
    id: string
    activity: number
    isIndoor?: boolean
    source: string
    startedAt: string
    seconds: number
    gaveHeartRate: boolean
    gaveEnergy: boolean
  }[]
}

export interface Measurements {
  heartRate?: HeartRateRecord
  energy?: EnergyRecord
}

/** The user's own exercise, by its id, or a catalog exercise, by its key. */
export type ExerciseRef = { own: string; catalog?: never } | { catalog: string; own?: never }

export interface Entry {
  id: string
  exercise: ExerciseRef
  /**
   * Only where nobody else knows it: on an entry of a catalog exercise and
   * on one whose own exercise is gone. Otherwise the name is the exercise's.
   */
  name?: string
  notes: string
  instructions: string
  mode: string
  assistance: string
  effortScale: string
  /** Shared by the entries of one superset. */
  superset?: string
  machine?: string
  startSide?: string
  sets: LoggedSet[]
}

export interface LoggedSet {
  id: string
  side: string
  effort?: number
  supersetPosition?: number
  sideOrder?: number
  done: boolean
  doneAt?: string
  timing?: { startedAt: string; pauses: { from: string; to: string }[]; seconds: number; heartRate?: number }
  values: Value[]
}

export interface Value {
  key: string
  label: string
  type: string
  text?: string
  number?: number
}

/** The catalog as the newest app among the devices ships it. */
export interface Catalog {
  writtenByBuild: number
  exercises: Record<string, CatalogExercise>
}

export interface CatalogExercise {
  name: string
  category: string
  muscleGroupNames: string[]
  secondaryMuscleGroupNames: string[]
  tracksSets: boolean
  sides: string
  offersAssistance: boolean
  fields: Field[]
}

export interface CatalogSetting {
  restSeconds?: number
  /** Of an own exercise the catalog adopted; kept, not shown. */
  photo?: Photo
}

export interface Redirects {
  exercises: Record<string, { into: ExerciseRef; fields: { from: string; to?: string }[] }>
  gyms: Record<string, string>
  machines: Record<string, string>
}

/** When each record was last changed, a table for each kind. */
export interface Stamps {
  exercises: Record<string, string>
  machines: Record<string, string>
  gyms: Record<string, string>
  templates: Record<string, string>
  workouts: Record<string, string>
  measurements: Record<string, string>
  catalogSettings: Record<string, string>
  templateOrder?: string
}

export class DocumentError extends Error {
  constructor(
    message: string,
    readonly kind: 'notADocument' | 'tooNew' | 'inconsistent',
  ) {
    super(message)
  }
}

/** When a record was last changed, on whichever device; nothing before the first stamp. */
export function lastChange({ stamps: { templateOrder, ...tables } }: SyncDocument): string | undefined {
  // All of them moments in UTC to the second, so the last in order is the latest.
  return Object.values(tables)
    .flatMap((table) => Object.values(table))
    .concat(templateOrder ?? [])
    .reduce<string | undefined>((latest, stamp) => (latest === undefined || stamp > latest ? stamp : latest), undefined)
}

/** The photos a document names, each once: the server takes it only when it has them all. */
export function photosOf({ exercises, machines, catalogSettings }: SyncDocument): string[] {
  const records: { photo?: Photo }[] = [exercises, machines, catalogSettings].flatMap((table) => Object.values(table))
  return [...new Set(records.flatMap(({ photo }) => photo?.hash ?? []))].sort()
}

/** Of a document unpacked, 64 MiB, as in the app (`Gzip.largest`). */
export const largestDocument = 64 * 1024 * 1024

/** A document's bytes as the server keeps them: gzipped, or the JSON alone. */
export function readDocument(bytes: Uint8Array): SyncDocument {
  const gzipped = bytes[0] === 0x1f && bytes[1] === 0x8b
  // What the last four bytes say it unpacks to is also all the room `gunzipSync` makes for it.
  if (gzipped && new DataView(bytes.buffer, bytes.byteOffset).getUint32(bytes.byteLength - 4, true) > largestDocument) {
    throw new DocumentError('This is more data than HippoTrophy Web reads.', 'notADocument')
  }
  let json: string
  try {
    json = strFromU8(gzipped ? gunzipSync(bytes) : bytes)
  } catch {
    throw new DocumentError('This is not HippoTrophy data.', 'notADocument')
  }
  return parseDocument(json)
}

const tables = ['exercises', 'machines', 'gyms', 'templates', 'workouts', 'measurements', 'catalog', 'catalogSettings', 'redirects', 'stamps', 'writes'] as const

/**
 * One written in a newer format is refused, not half-read. Every section has
 * to be there, as in the app: an empty table is written as one.
 */
export function parseDocument(json: string): SyncDocument {
  let raw: unknown
  try {
    raw = JSON.parse(json)
  } catch {
    throw new DocumentError('This is not HippoTrophy data.', 'notADocument')
  }
  const isObject = (value: unknown): value is Record<string, unknown> =>
    typeof value === 'object' && value !== null && !Array.isArray(value)
  const version = isObject(raw) ? raw.syncFormat : undefined
  if (!isObject(raw) || typeof version !== 'number') throw new DocumentError('This is not HippoTrophy data.', 'notADocument')
  if (version > documentFormat) {
    throw new DocumentError(
      `This data was written by a newer HippoTrophy (sync format ${version}). Update HippoTrophy Web to read it.`,
      'tooNew',
    )
  }
  const whole =
    version === documentFormat &&
    tables.every((name) => isObject(raw[name])) &&
    Array.isArray(raw.templateOrder) &&
    isObject((raw.catalog as Record<string, unknown>).exercises)
  if (!whole) throw new DocumentError('This is not HippoTrophy data.', 'notADocument')
  return raw as unknown as SyncDocument
}
