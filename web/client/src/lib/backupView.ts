import {
  currentFormat,
  type BackupFile,
  type EntryRecord,
  type ExerciseRecord,
  type SetRecord,
  type TemplateRecord,
  type WorkoutRecord,
} from './backup'
import type { Zone } from './calendar'
import { DocumentError, type Entry, type Photo, type SyncDocument, type Template } from './document'
import { syncDate } from './sync'

/**
 * The document as the backup it would be: ids turned into names, what was
 * measured put back on its workout, a planned day made a moment. Everything
 * that shows and counts — lists, statistics, diagrams — reads a backup and
 * goes on reading this.
 *
 * It expects a document as a device writes it: an entry of an own exercise
 * that has no name finds its exercise. One that does not is refused, not
 * shown under a made-up name.
 *
 * What a backup has and a document has not, the view decides: exercises
 * stand by name (their order is nowhere shown), a photo is called by its
 * hash, a planned day begins where `zone` is at home.
 *
 * And what a document has and a backup has not, the view keeps on entries
 * and sets: their ids, by which a change made here finds its way back
 * (`applying.ts`).
 */
export function backupView(document: SyncDocument, at: Date = new Date(), zone: Zone = 'local'): BackupFile {
  const settings = document.catalogSettings
  const exercises: ExerciseRecord[] = [
    ...Object.entries(document.catalog.exercises).map(([catalogKey, exercise]) =>
      clean<ExerciseRecord>({ ...exercise, catalogKey, restSeconds: settings[catalogKey]?.restSeconds }),
    ),
    ...Object.values(document.exercises).map(({ photo, ...exercise }) =>
      clean<ExerciseRecord>({ ...exercise, ...photoFields(photo) }),
    ),
  ].sort((a, b) => byName(a.name, b.name) || byText(a.catalogKey ?? '', b.catalogKey ?? ''))

  const machines = Object.values(document.machines)
    .map(({ name, photo }) => clean({ name, ...photoFields(photo) }))
    .sort((a, b) => byName(a.name, b.name))

  const gyms = Object.values(document.gyms)
    .map((gym) => ({
      name: gym.name,
      machines: gym.machines.flatMap((id) => document.machines[id]?.name ?? []).sort(byName),
    }))
    .sort((a, b) => byName(a.name, b.name))

  const entries = (list: Entry[]) => entryRecords(list, document)
  const gymName = (id: string | undefined) => (id ? document.gyms[id]?.name : undefined)

  const workouts = Object.entries(document.workouts)
    .map(([id, workout]) =>
      clean<WorkoutRecord>({
        id: id.toUpperCase(),
        name: workout.name,
        date: workout.date,
        notes: workout.notes,
        durationSeconds: workout.durationSeconds,
        gym: gymName(workout.gym),
        heartRate: document.measurements[id]?.heartRate,
        energy: document.measurements[id]?.energy,
        healthImport: workout.healthImport && {
          ...workout.healthImport,
          entries: workout.healthImport.entries.map((entry) => ({ ...entry, id: entry.id.toUpperCase() })),
        },
        exercises: entries(workout.exercises),
      }),
    )
    .sort((a, b) => byText(b.date, a.date) || byText(a.id, b.id))

  const templates = Object.entries(document.templates)
  const record = ([id, template]: [string, Template]): TemplateRecord =>
    clean<TemplateRecord>({
      id: id.toUpperCase(),
      name: template.name,
      notes: template.notes,
      deletedAt: template.deletedAt,
      plannedFor: template.plannedFor && syncDate(startOfPlannedDay(template.plannedFor, zone)),
      gym: gymName(template.gym),
      exercises: entries(template.exercises),
    })
  const shelf = new Map(templates.filter(([, template]) => !template.deletedAt))
  const place = new Map([...new Set(document.templateOrder)].map((id, index) => [id, index]))
  // One the order does not know yet stands behind the others, never nowhere.
  const onShelf = [...shelf].sort(
    ([a], [b]) => (place.get(a) ?? Infinity) - (place.get(b) ?? Infinity) || (place.has(a) ? 0 : byText(a, b)),
  )
  // Recently Deleted as the app lists it: the latest first.
  const deleted = templates
    .filter(([, template]) => template.deletedAt)
    .sort(([a, first], [b, second]) => byText(second.deletedAt!, first.deletedAt!) || byName(first.name, second.name) || byText(a, b))

  return {
    formatVersion: currentFormat,
    exportedAt: syncDate(at),
    exercises,
    workouts,
    templates: [...onShelf, ...deleted].map(record),
    gyms,
    machines,
  }
}

/** The document as a backup to keep: the view without what only the page needs, which no backup says. */
export function backupOf(document: SyncDocument, at: Date, zone: Zone = 'local'): BackupFile {
  const view = backupView(document, at, zone)
  const entries = (list: EntryRecord[]) =>
    list.map(({ id: _, own: __, ...entry }) => ({ ...entry, sets: entry.sets.map(({ id: _, ...set }) => set) }))
  return {
    ...view,
    workouts: view.workouts?.map((workout) => ({ ...workout, exercises: entries(workout.exercises) })),
    templates: view.templates?.map((template) => ({ ...template, exercises: entries(template.exercises) })),
  }
}

/** The name a photo goes by in the view, and under which its bytes are kept. */
export function photoName(hash: string): string {
  return `photos/${hash}.jpg`
}

/** The hash in such a name. */
export function photoHash(name: string): string {
  return name.replace(/^photos\//, '').replace(/\.jpg$/, '')
}

function photoFields(photo: Photo | undefined): { photo?: string; photoFraming?: Photo['framing'] } {
  return photo ? { photo: photoName(photo.hash), photoFraming: photo.framing } : {}
}

function entryRecords(entries: Entry[], document: SyncDocument): EntryRecord[] {
  // A superset is a number in a backup, counted in each workout from 1.
  const supersets = new Map<string, number>()
  return entries.map((entry) => {
    if (entry.superset && !supersets.has(entry.superset)) supersets.set(entry.superset, supersets.size + 1)
    return clean<EntryRecord>({
      id: entry.id,
      own: entry.exercise.own,
      exercise: exerciseName(entry, document),
      catalogKey: entry.exercise.catalog,
      notes: entry.notes,
      instructions: entry.instructions,
      mode: entry.mode,
      assistance: entry.assistance,
      effortScale: entry.effortScale,
      supersetGroup: entry.superset ? supersets.get(entry.superset) : undefined,
      machine: entry.machine ? document.machines[entry.machine]?.name : undefined,
      startSide: entry.startSide,
      sets: entry.sets.map((set) => clean<SetRecord>(set)),
    })
  })
}

function exerciseName(entry: Entry, document: SyncDocument): string {
  if (entry.name !== undefined) return entry.name
  const own = entry.exercise.own !== undefined ? document.exercises[entry.exercise.own] : undefined
  if (!own) {
    throw new DocumentError(`The entry ${entry.id} names no exercise and its own exercise is not there.`, 'inconsistent')
  }
  return own.name
}

/** The moment a planned day begins, where `zone` is at home. */
function startOfPlannedDay(day: string, zone: Zone): Date {
  const parts = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day)
  if (!parts) throw new DocumentError(`A workout is planned for "${day}", which is no day.`, 'inconsistent')
  const [year, month, date] = [Number(parts[1]), Number(parts[2]), Number(parts[3])]
  return zone === 'utc' ? new Date(Date.UTC(year, month - 1, date)) : new Date(year, month - 1, date)
}

/** Without the keys that hold nothing: a backup does not write them. */
function clean<T extends object>(record: T): T {
  return Object.fromEntries(Object.entries(record).filter(([, value]) => value !== undefined)) as T
}

function byText(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

/** As the app sorts names, near enough: digits as numbers, case and accents last. */
function byName(a: string, b: string): number {
  return a.localeCompare(b, 'en', { numeric: true, sensitivity: 'base' }) || byText(a, b)
}
