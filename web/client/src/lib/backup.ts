import { unzipSync, strFromU8 } from 'fflate'

/**
 * A backup as the iPhone app writes it, format 31 — described in the app's
 * repository (`HippoTrophy/Backup/BackupFile.swift`). A newer one is refused,
 * not half-read. Formats 26 to 30 are 31 without what came since: 27 the time
 * of a set, 28 the heart rate of a workout, 29 how a set was timed and a
 * field type for the heart rate, which `withHeartRates` brings to the older
 * ones, 30 the calories of a workout and what it has from Apple Health, 31 the
 * day a template was deleted, where the older ones have an archive that
 * `withTrash` empties.
 */
export const currentFormat = 31
export const oldestFormat = 26

export interface BackupFile {
  formatVersion: number
  exportedAt: string
  exercises?: ExerciseRecord[]
  workouts?: WorkoutRecord[]
  templates?: TemplateRecord[]
  gyms?: { name: string; machines: string[] }[]
  machines?: { name: string; photo?: string; photoFraming?: { x: number; y: number; zoom: number } }[]
}

export interface ExerciseRecord {
  name: string
  category: string
  muscleGroupNames: string[]
  secondaryMuscleGroupNames?: string[]
  tracksSets: boolean
  sides: string
  offersAssistance?: boolean
  fields: { key: string; label: string; type: string }[]
  catalogKey?: string
  restSeconds?: number
  photo?: string
  /** Which part of the photo a tile shows; absent for the middle, unzoomed. */
  photoFraming?: { x: number; y: number; zoom: number }
}

export interface WorkoutRecord {
  id: string
  name: string
  date: string
  notes: string
  durationSeconds?: number
  gym?: string
  /** What was measured and where it came from. Shown, and never sent back:
   * the app holds on to it when a workout is changed here. */
  heartRate?: HeartRateRecord
  energy?: EnergyRecord
  healthImport?: HealthImportRecord
  exercises: EntryRecord[]
}

export interface HeartRateRecord {
  average: number
  maximum: number
  parts: { startedAt: string; secondsPerValue: number; values: number[] }[]
}

/** Kilocalories; `resting` is absent where only the active part is known. */
export interface EnergyRecord {
  active: number
  resting?: number
}

/** What a workout has from Apple Health. */
export interface HealthImportRecord {
  /** Whether the workout is there because of it, not only its heart rate and calories. */
  createdWorkout: boolean
  entries: {
    id: string
    /** Apple's number for the kind of training, an `HKWorkoutActivityType`. */
    activity: number
    isIndoor?: boolean
    source: string
    startedAt: string
    seconds: number
    gaveHeartRate: boolean
    gaveEnergy: boolean
  }[]
}

export interface TemplateRecord {
  id: string
  name: string
  notes: string
  /** When it was deleted, for one in Recently Deleted. */
  deletedAt?: string
  plannedFor?: string
  gym?: string
  exercises: EntryRecord[]
}

export interface EntryRecord {
  /** Which entry of the document this is, in the view of one; a backup says neither this nor the next. */
  id?: string
  /** The own exercise it is of, by its id. */
  own?: string
  exercise: string
  catalogKey?: string
  notes: string
  instructions?: string
  mode: string
  assistance?: string
  effortScale: string
  supersetGroup?: number
  machine?: string
  startSide?: string
  sets: SetRecord[]
}

export interface SetRecord {
  /** Which set of the document this is, in the view of one; never in a backup. */
  id?: string
  side: string
  effort?: number
  supersetPosition?: number
  sideOrder?: number
  /** Absent in a file means done. */
  done?: boolean
  /** When it was done; like the heart rate, the app's alone. */
  doneAt?: string
  /** How a set was timed with the clock, and what Done made of it. The app's
   * alone too: correct the duration here, and it averages the heart rate
   * over the new one itself. */
  timing?: { startedAt: string; pauses: { from: string; to: string }[]; seconds: number; heartRate?: number }
  values: ValueRecord[]
}

export interface ValueRecord {
  key: string
  label: string
  type: string
  text?: string
  number?: number
}

export class BackupError extends Error {
  constructor(
    message: string,
    readonly kind: 'notABackup' | 'tooNew' | 'tooOld',
  ) {
    super(message)
  }
}

/** A backup's bytes, whichever wrapping: a ZIP with `backup.json` and photos, or the JSON alone. */
export function readBackup(bytes: Uint8Array): { file: BackupFile; photos: Map<string, Uint8Array> } {
  const photos = new Map<string, Uint8Array>()
  let json: string
  if (bytes[0] === 0x50 && bytes[1] === 0x4b && bytes[2] === 0x03 && bytes[3] === 0x04) {
    const contents = unzipSync(bytes)
    const backup = contents['backup.json']
    if (!backup) throw new BackupError('This ZIP file holds no backup.json.', 'notABackup')
    json = strFromU8(backup)
    for (const [name, data] of Object.entries(contents)) {
      if (name.startsWith('photos/')) photos.set(name, data)
    }
  } else {
    json = strFromU8(bytes)
  }
  return { file: parseBackup(json), photos }
}

export function parseBackup(json: string): BackupFile {
  let raw: unknown
  try {
    raw = JSON.parse(json)
  } catch {
    throw new BackupError('This file is not a HippoTrophy backup.', 'notABackup')
  }
  const version = (raw as { formatVersion?: unknown })?.formatVersion
  if (typeof version !== 'number') throw new BackupError('This file is not a HippoTrophy backup.', 'notABackup')
  if (version > currentFormat) {
    throw new BackupError(
      `This backup was written by a newer HippoTrophy (format ${version}). Update HippoTrophy Web to read it.`,
      'tooNew',
    )
  }
  if (version < oldestFormat) {
    throw new BackupError(
      `This backup is in format ${version}, older than HippoTrophy Web reads. Open the app on your iPhone once: it uploads in the current format.`,
      'tooOld',
    )
  }
  const file = { ...(raw as BackupFile), formatVersion: currentFormat }
  if (version < 29) withHeartRates(file)
  return version < 31 ? withTrash(file) : file
}

/**
 * Before format 31 a template could be archived. As the app brings it on
 * (`BackupFileV30`): one kept for good is back on the shelf, behind the
 * others, and a planned workout is deleted — since when, only the iPhone will
 * say, so the day of the backup stands for it.
 */
function withTrash(file: BackupFile): BackupFile {
  type Old = TemplateRecord & { archived?: boolean }
  const templates = file.templates as Old[] | undefined
  if (!templates) return file
  const comesBack = (t: Old) => t.archived === true && !t.plannedFor
  const inOrder = [...templates.filter((t) => !comesBack(t)), ...templates.filter(comesBack)]
  return {
    ...file,
    templates: inOrder.map(({ archived, ...template }) =>
      archived && template.plannedFor ? { ...template, deletedAt: file.exportedAt } : template,
    ),
  }
}

/**
 * Before format 29 the catalog's bike and treadmill logged their heart rate
 * as a plain number; since then it has a type of its own. Brought on as the
 * app does (`BackupFileV28`), or a change made here would not match what the
 * updated app holds. An own exercise keeps what it was given.
 */
function withHeartRates(file: BackupFile): BackupFile {
  const bring = (catalogKey: string | undefined, values: { label: string; type: string; number?: number }[]) => {
    if (catalogKey !== 'exercise-bike' && catalogKey !== 'treadmill') return
    for (const value of values) {
      if (value.type !== 'number' || value.label.trim().toLowerCase() !== 'heart rate') continue
      value.type = 'heartRate'
      if (value.number != null) value.number = Math.round(value.number)
    }
  }
  for (const exercise of file.exercises ?? []) bring(exercise.catalogKey, exercise.fields)
  for (const { exercises } of [...(file.workouts ?? []), ...(file.templates ?? [])]) {
    for (const entry of exercises) for (const set of entry.sets) bring(entry.catalogKey, set.values)
  }
  return file
}
