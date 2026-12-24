import {
  BackupError, type BackupFile, type EntryRecord, type ExerciseRecord, type SetRecord, type TemplateRecord, type WorkoutRecord,
} from './backup'
import { syncDate } from './sync'

/**
 * A backup looked at field by field before anything of it goes into the
 * document all devices share. The app reads that document as strictly as
 * this, and as a whole: one workout without a date in it, and no device
 * could sync any more. So a file that is damaged, or was put together by
 * hand and is not quite right, is refused here, before anything is written.
 *
 * What comes out has exactly the fields a backup has, ids and moments
 * written as the document writes them.
 */
export function sound(file: BackupFile): BackupFile {
  return backup(file, [])
}

type Path = (string | number)[]
type Check<T> = (value: unknown, path: Path) => T

function damaged(path: Path): never {
  const place = path.map((part) => (typeof part === 'number' ? `[${part + 1}]` : `.${part}`)).join('').replace(/^\./, '')
  throw new BackupError(`This backup is damaged: ${place} is not what it should be. Nothing was brought in.`, 'notABackup')
}

const text: Check<string> = (value, path) => (typeof value === 'string' ? value : damaged(path))
const flag: Check<boolean> = (value, path) => (typeof value === 'boolean' ? value : damaged(path))
const number: Check<number> = (value, path) => (typeof value === 'number' && Number.isFinite(value) ? value : damaged(path))
const whole: Check<number> = (value, path) => (Number.isSafeInteger(value) ? (value as number) : damaged(path))
const id: Check<string> = (value, path) =>
  typeof value === 'string' && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value) ? value.toLowerCase() : damaged(path)
const moment: Check<string> = (value, path) => {
  // As ISO 8601 has it, with the time; `Date` alone takes a good deal more.
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:?\d{2})$/.test(value)) damaged(path)
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? damaged(path) : syncDate(date)
}
/** One of the words the app knows, or what it takes an unknown one for. */
const oneOf = (words: string[], otherwise: string): Check<string> => (value, path) => {
  const word = text(value, path)
  return words.includes(word) ? word : otherwise
}
/** What only the page's own view of a document says. */
const notInAFile: Check<undefined> = () => undefined

const isMissing = (value: unknown) => value === undefined || value === null
const maybe = <T>(check: Check<T>): Check<T | undefined> => (value, path) => (isMissing(value) ? undefined : check(value, path))
const or = <T>(otherwise: T, check: Check<T>): Check<T> => (value, path) => (isMissing(value) ? otherwise : check(value, path))
const list = <T>(check: Check<T>): Check<T[]> => (value, path) =>
  Array.isArray(value) ? value.map((item, index) => check(item, [...path, index])) : damaged(path)

/** Every field a type has, so that none added to it later goes unlooked at. */
const record = <T extends object>(checks: { [K in keyof T]-?: Check<T[K]> }): Check<T> => (value, path) => {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) damaged(path)
  const given = value as Record<string, unknown>
  const fields = (Object.keys(checks) as (keyof T & string)[]).map((key) => [key, checks[key](given[key], [...path, key])] as const)
  return Object.fromEntries(fields.filter(([, field]) => field !== undefined)) as T
}

const framing = maybe(record({ x: number, y: number, zoom: number }))

const exercise = record<ExerciseRecord>({
  name: text, category: text, muscleGroupNames: list(text), secondaryMuscleGroupNames: or<string[]>([], list(text)),
  tracksSets: flag, sides: oneOf(['both', 'one', 'either'], 'either'), offersAssistance: or(false, flag),
  fields: list(record({ key: text, label: text, type: text })),
  catalogKey: maybe(text), restSeconds: maybe(whole), photo: maybe(text), photoFraming: framing,
})

const set = record<SetRecord>({
  id: notInAFile, side: oneOf(['both', 'left', 'right'], 'both'), effort: maybe(number), supersetPosition: maybe(whole), sideOrder: maybe(whole), done: or(true, flag), doneAt: maybe(moment),
  timing: maybe(record({
    startedAt: moment, pauses: list(record({ from: moment, to: moment })), seconds: whole, heartRate: maybe(whole),
  })),
  values: list(record({ key: text, label: text, type: text, text: maybe(text), number: maybe(number) })),
})

const entry = record<EntryRecord>({
  id: notInAFile, own: notInAFile, exercise: text, catalogKey: maybe(text), notes: text, instructions: or('', text),
  mode: oneOf(['bilateral', 'oneSided', 'perSide'], 'bilateral'), assistance: or('unassisted', oneOf(['unassisted', 'machine'], 'unassisted')),
  effortScale: oneOf(['off', 'levels', 'rir'], 'off'),
  supersetGroup: maybe(whole), machine: maybe(text), startSide: maybe(text), sets: list(set),
})

const workout = record<WorkoutRecord>({
  id, name: text, date: moment, notes: text, durationSeconds: maybe(whole), gym: maybe(text),
  heartRate: maybe(record({
    average: whole, maximum: whole, parts: list(record({ startedAt: moment, secondsPerValue: whole, values: list(whole) })),
  })),
  energy: maybe(record({ active: whole, resting: maybe(whole) })),
  healthImport: maybe(record({
    createdWorkout: flag,
    entries: list(record({
      id, activity: whole, isIndoor: maybe(flag), source: text, startedAt: moment, seconds: whole, gaveHeartRate: flag, gaveEnergy: flag,
    })),
  })),
  exercises: list(entry),
})

const template = record<TemplateRecord>({
  id, name: text, notes: text, deletedAt: maybe(moment), plannedFor: maybe(moment), gym: maybe(text), exercises: list(entry),
})

const backup = record<BackupFile>({
  formatVersion: whole, exportedAt: moment, exercises: maybe(list(exercise)), workouts: maybe(list(workout)), templates: maybe(list(template)),
  gyms: maybe(list(record({ name: text, machines: list(text) }))),
  machines: maybe(list(record({ name: text, photo: maybe(text), photoFraming: framing }))),
})
