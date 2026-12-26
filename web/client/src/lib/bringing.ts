import { readBackup, type BackupFile, type EntryRecord, type ExerciseRecord, type SetRecord, type TemplateRecord, type WorkoutRecord } from './backup'
import { dayKey } from './calendar'
import type { Entry, ExerciseRef, Field, LoggedSet, Photo, SyncDocument } from './document'
import { Draft, inReadingOrder, type Making, type Named } from './draft'
import { effortLabel } from './effort'
import { count } from './format'
import { same } from './merge'
import { aligned, suggested } from './merging'
import { sound } from './soundBackup'
import { category, exerciseKey, identity, muscle } from './training'

/**
 * A backup brought into the document all devices share, as the app's import
 * brings one into its store (`ImportPlanner`, `BackupImporter`): what is
 * there stays, what is not is added. A workout or a template is known by its
 * id, a catalog exercise by its key; an own exercise, a gym and a machine by
 * their name.
 *
 * Where the app would ask — the file says something else about an exercise
 * that is here —, the answer is always the one it suggests: mine.
 */
export function broughtIn(document: SyncDocument, { file, photos }: Arriving, choice: ImportChoice, making: Making = {}): Brought {
  return new Arrival(document, file, photos, choice, making).unpacked()
}

/** What to bring; gyms and machines always come along, as in the app's import. */
export interface ImportChoice {
  exercises: boolean
  workouts: boolean
  templates: boolean
}

export interface Arriving {
  /** Looked through by `sound`. */
  file: BackupFile
  /** The hash of each photo in the package, by the name the file has for it. */
  photos: Map<string, string>
}

/** A backup file as it was picked, ready to bring in. */
export interface Unpacked {
  arriving: Arriving
  /** The photos themselves, by their hash. */
  photos: Map<string, Uint8Array>
}

/**
 * Reads a backup's bytes, refusing one that is damaged. A photo is a JPEG in
 * every backup the app writes; something else under that name is none.
 */
export async function unpack(bytes: Uint8Array): Promise<Unpacked> {
  const { file, photos } = readBackup(bytes)
  const hashes = new Map<string, string>()
  const byHash = new Map<string, Uint8Array>()
  for (const [name, photo] of photos) {
    if (photo[0] !== 0xff || photo[1] !== 0xd8 || photo[2] !== 0xff) continue
    const digest = await crypto.subtle.digest('SHA-256', photo as BufferSource)
    const hash = [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, '0')).join('')
    hashes.set(name, hash)
    byHash.set(hash, photo)
  }
  return { arriving: { file: sound(file), photos: hashes }, photos: byHash }
}

export type Counted = 'workouts' | 'templates' | 'exercises' | 'gyms' | 'machines' | 'photos'

export interface Brought {
  document: SyncDocument
  /** How many of each were added. */
  added: Record<Counted, number>
  /** How many of the file's were here already, by their id or name. */
  known: Record<'workouts' | 'templates' | 'exercises', number>
  /** Exercises of the file's own that are here and say something else: they stay as they are here. */
  differing: string[]
  /** Photos the file names that are not in it. */
  photosMissing: number
  /** Whether anything here says something else than before: a gym that gained a machine is not counted above. */
  changes: boolean
}

/** What an import adds, for beside its button. */
export function addedText({ added, changes }: Brought): string {
  const kinds: [Counted, string][] = [
    ['workouts', 'workout'], ['templates', 'template'], ['exercises', 'exercise'], ['gyms', 'gym'], ['machines', 'machine'], ['photos', 'photo'],
  ]
  const parts = kinds.filter(([kind]) => added[kind] > 0).map(([kind, one]) => count(added[kind], one))
  if (parts.length === 0) return changes ? 'Adds details to what is here.' : 'Nothing new to bring.'
  const last = parts.pop()!
  return `Adds ${parts.length > 0 ? `${parts.join(', ')} and ` : ''}${last}.`
}

/** The exercise an entry of the file is logged with here. */
interface Target {
  ref: ExerciseRef
  name: string
  /** The fields its values are lined up with, and under which of their keys; nothing where they stay as they were logged. */
  lined?: { fields: Field[]; keyRewrite: Map<string, string> }
}

class Arrival extends Draft {
  private readonly added: Brought['added'] = { workouts: 0, templates: 0, exercises: 0, gyms: 0, machines: 0, photos: 0 }
  private readonly known: Brought['known'] = { workouts: 0, templates: 0, exercises: 0 }
  private readonly differing: string[] = []
  private photosMissing = 0
  /** The file's exercises by what they are, each of them once. */
  private readonly records = new Map<string, ExerciseRecord>()
  private readonly targets = new Map<string, Target>()

  constructor(
    private readonly before: SyncDocument,
    private readonly file: BackupFile,
    private readonly photos: Map<string, string>,
    private readonly choice: ImportChoice,
    making: Making,
  ) {
    super(before, making)
    for (const record of file.exercises ?? []) {
      const key = identity(record.name, record.catalogKey)
      // The same one twice is one exercise, and the first spelling stands.
      if (exerciseKey(record.name) !== '' && !this.records.has(key)) this.records.set(key, record)
    }
  }

  unpacked(): Brought {
    if (this.choice.exercises) for (const record of this.records.values()) this.bringExercise(record)
    // Gyms and machines come along with anything.
    for (const { name, photo, photoFraming } of this.file.machines ?? []) this.bringMachine(name, photo, photoFraming)
    for (const { name, machines } of this.file.gyms ?? []) this.bringGym(name, machines)
    if (this.choice.workouts) for (const workout of this.file.workouts ?? []) this.bringWorkout(workout)
    if (this.choice.templates) this.bringTemplates(this.file.templates ?? [])
    const { added, known, differing, photosMissing } = this
    const document = this.finished()
    return { document, added, known, differing, photosMissing, changes: !same(document.stamps, this.before.stamps) }
  }

  // MARK: Exercises

  private bringExercise(record: ExerciseRecord) {
    const own = record.catalogKey === undefined
    const found = this.match(record.name, record.catalogKey)
    const target = this.target(record.name, record.catalogKey, [])
    // New, and all of it there with that.
    if (!found) return
    // Every device has the catalog: one of those found is no news.
    if (own) this.known.exercises += 1
    if (own && this.differs(record, found)) this.differing.push(record.name)
    if (found.catalog !== undefined) {
      this.adoptRest(record, found.catalog)
    } else if (target.lined) {
      // The same exercise: a rest or a photo it lacks here comes from the file.
      const here = this.next.exercises[found.own]!
      this.put('exercises', found.own, {
        ...here, restSeconds: here.restSeconds ?? record.restSeconds, photo: here.photo ?? this.photo(record.photo, record.photoFraming),
      })
    }
  }

  /** A rest is how somebody trains an exercise: one set here stays, and one that is missing comes from the file. */
  private adoptRest({ restSeconds }: ExerciseRecord, catalogKey: string) {
    const setting = this.next.catalogSettings[catalogKey]
    if (restSeconds !== undefined && setting?.restSeconds === undefined) {
      this.put('catalogSettings', catalogKey, { ...setting, restSeconds })
    }
  }

  private add(record: ExerciseRecord): string {
    const id = this.idFor(`exercises/${exerciseKey(record.name)}`)
    const { name, tracksSets, sides, fields, restSeconds, photo, photoFraming } = record
    const muscles = (names: string[] = []) => [...new Set(names.flatMap((raw) => muscle(raw) ?? []))]
    this.put('exercises', id, {
      name,
      category: category(record.category) ?? '',
      muscleGroupNames: muscles(record.muscleGroupNames),
      secondaryMuscleGroupNames: muscles(record.secondaryMuscleGroupNames),
      tracksSets, sides, offersAssistance: record.offersAssistance ?? false, fields, restSeconds, photo: this.photo(photo, photoFraming),
    })
    this.added.exercises += 1
    return id
  }

  /**
   * The exercise a name or a catalog key means here (`ExerciseNaming.match`):
   * a catalog exercise by its key; failing that by name, its own kind first.
   * In a file that has both, an own exercise is not the catalog's of its name
   * (`ImportPlanner.plan`).
   */
  private match(name: string, catalogKey: string | undefined): ExerciseRef | undefined {
    const { exercises } = this.next.catalog
    if (catalogKey !== undefined && exercises[catalogKey]) return { catalog: catalogKey }
    const key = exerciseKey(name)
    const id = this.find('exercises', name)
    const own: ExerciseRef | undefined = id === undefined ? undefined : { own: id }
    const named = Object.keys(exercises).sort().find((catalog) => exerciseKey(exercises[catalog]!.name) === key)
    const catalog: ExerciseRef | undefined = named === undefined ? undefined : { catalog: named }
    if (catalogKey !== undefined) return catalog ?? own
    const hasBoth = named !== undefined && this.records.has(identity(name, undefined)) && this.records.has(identity(name, named))
    return own ?? (hasBoth ? undefined : catalog)
  }

  private exerciseAt(ref: ExerciseRef) {
    return ref.own !== undefined ? this.next.exercises[ref.own]! : this.next.catalog.exercises[ref.catalog]!
  }

  /**
   * What an entry of the file hangs on here: the exercise of its name, or
   * the file's own, which comes along with it. Where the file does not have
   * it either, one is made up from the first set, so that no entry is left
   * without.
   */
  private target(name: string, catalogKey: string | undefined, sets: SetRecord[], assisted = false): Target {
    const key = identity(name, catalogKey)
    const known = this.targets.get(key)
    if (known) return known
    const record = this.records.get(key)
    const found = this.match(name, catalogKey)
    let target: Target
    if (found) {
      const here = this.exerciseAt(found)
      target = { ref: found, name: here.name, lined: record && this.isSame(record, found) ? byTitle(record.fields, here.fields) : undefined }
    } else if (record && catalogKey !== undefined) {
      // Of a newer catalog than the one here: the iPhone brings the exercise, the file says what it logs.
      this.adoptRest(record, catalogKey)
      target = { ref: { catalog: catalogKey }, name: record.name, lined: { fields: record.fields, keyRewrite: new Map() } }
    } else {
      const own = this.add(record ?? madeUp(name, sets, assisted))
      const { fields } = this.next.exercises[own]!
      target = { ref: { own }, name, lined: { fields, keyRewrite: new Map() } }
    }
    this.targets.set(key, target)
    return target
  }

  /**
   * Whether the file's exercise and the one here are one: they log the same
   * things, in whatever order, as many of each. A catalog exercise is as the
   * catalog has it; one that says something else is another.
   */
  private isSame(record: ExerciseRecord, found: ExerciseRef): boolean {
    const here = this.exerciseAt(found)
    const shape = (fields: Field[]) => fields.map(({ label, type }) => `${type}/${exerciseKey(label)}`).sort().join('\n')
    if (here.tracksSets !== record.tracksSets || shape(here.fields) !== shape(record.fields)) return false
    return found.own !== undefined || !this.differs(record, found)
  }

  /** `ImportPlanner.differences`, and what makes two exercises of one name two. */
  private differs(record: ExerciseRecord, found: ExerciseRef): boolean {
    const here = this.exerciseAt(found)
    const filed = (names: string[] = []) => [...new Set(names)].sort().join()
    const order = (fields: Field[]) => fields.map(({ label, type }) => `${type}/${exerciseKey(label)}`).join('\n')
    return exerciseKey(here.category) !== exerciseKey(record.category)
      || (record.muscleGroupNames.length > 0
        && (filed(here.muscleGroupNames) !== filed(record.muscleGroupNames)
          || filed(here.secondaryMuscleGroupNames) !== filed(record.secondaryMuscleGroupNames)))
      || (found.own !== undefined && (here.sides !== record.sides || here.offersAssistance !== (record.offersAssistance ?? false)))
      || here.tracksSets !== record.tracksSets
      || order(here.fields) !== order(record.fields)
  }

  // MARK: Gyms, machines and photos

  /** The one of that name, or a new one. Nothing for a name that is empty. */
  private named(kind: Exclude<Named, 'exercises'>, name: string): string | undefined {
    const key = exerciseKey(name)
    if (key === '') return undefined
    const known = this.find(kind, name)
    if (known !== undefined) return known
    const id = this.idFor(`${kind}/${key}`)
    if (kind === 'gyms') this.put('gyms', id, { name: name.trim(), machines: [] })
    else this.put('machines', id, { name: name.trim() })
    this.added[kind] += 1
    return id
  }

  private bringMachine(name: string, photo: string | undefined, framing: Photo['framing']) {
    const id = this.named('machines', name)
    const here = id === undefined ? undefined : this.next.machines[id]!
    if (id !== undefined && here && !here.photo) this.put('machines', id, { ...here, photo: this.photo(photo, framing) })
  }

  private bringGym(name: string, machines: string[]) {
    const id = this.named('gyms', name)
    if (id === undefined) return
    const here = this.next.gyms[id]!
    const standing = machines.flatMap((machine) => this.named('machines', machine) ?? [])
    this.put('gyms', id, { ...here, machines: [...new Set([...here.machines, ...standing])].sort() })
  }

  private photo(name: string | undefined, framing: Photo['framing']): Photo | undefined {
    if (name === undefined) return undefined
    const hash = this.photos.get(name)
    if (hash === undefined) {
      this.photosMissing += 1
      return undefined
    }
    this.added.photos += 1
    return framing ? { hash, framing } : { hash }
  }

  // MARK: Workouts and templates

  private bringWorkout(workout: WorkoutRecord) {
    const { id, name, date, notes, durationSeconds, heartRate, energy, healthImport } = workout
    if (this.next.workouts[id]) {
      this.known.workouts += 1
      return
    }
    const gym = workout.gym === undefined ? undefined : this.named('gyms', workout.gym)
    this.put('workouts', id, { name, date, notes, durationSeconds, gym, healthImport, exercises: this.entries(workout.exercises) })
    if (heartRate || energy) this.put('measurements', id, { heartRate, energy })
    this.added.workouts += 1
  }

  /** New ones stand first, in the order of the file: what was just brought in is what is wanted next. */
  private bringTemplates(templates: TemplateRecord[]) {
    const fresh: string[] = []
    for (const template of templates) {
      const { id, name, notes, deletedAt, plannedFor } = template
      if (this.next.templates[id]) {
        this.known.templates += 1
        continue
      }
      this.put('templates', id, {
        name, notes, deletedAt,
        plannedFor: plannedFor === undefined ? undefined : dayKey(new Date(plannedFor), this.zone),
        gym: template.gym === undefined ? undefined : this.named('gyms', template.gym),
        exercises: this.entries(template.exercises),
      })
      this.added.templates += 1
      fresh.push(id)
    }
    if (fresh.length > 0) this.putOrder([...fresh, ...this.next.templateOrder])
  }

  private entries(entries: EntryRecord[]): Entry[] {
    const supersets = new Map<number, string>()
    return entries.map((entry) => {
      const { notes, mode, effortScale, supersetGroup, startSide } = entry
      const assistance = entry.assistance ?? 'unassisted'
      const assisted = assistance !== 'unassisted'
      const target = this.target(entry.exercise, entry.catalogKey, entry.sets, assisted)
      if (supersetGroup !== undefined && !supersets.has(supersetGroup)) supersets.set(supersetGroup, crypto.randomUUID())
      return {
        id: crypto.randomUUID(),
        exercise: target.ref,
        name: target.ref.own === undefined ? target.name : undefined,
        notes, instructions: entry.instructions ?? '', mode, assistance, effortScale,
        superset: supersetGroup === undefined ? undefined : supersets.get(supersetGroup),
        machine: entry.machine === undefined ? undefined : this.named('machines', entry.machine),
        startSide,
        sets: inReadingOrder(entry.sets.map((set) => brought(set, entry, target, assisted))),
      }
    })
  }
}

function brought(set: SetRecord, { effortScale, supersetGroup }: EntryRecord, { lined }: Target, assisted: boolean): LoggedSet {
  const { side, effort, supersetPosition, sideOrder, done = true, doneAt, timing, values } = set
  return {
    id: crypto.randomUUID(),
    side,
    // One the scale cannot hold says nothing.
    effort: effortLabel(effortScale, effort) === undefined ? undefined : effort,
    supersetPosition: supersetGroup === undefined ? undefined : supersetPosition,
    sideOrder, done, doneAt, timing,
    values: lined ? aligned(values, lined, assisted) : values,
  }
}

/**
 * Two devices key the same field differently, so a value finds its field here
 * by title and type, each field of the file one of its own, as a merge pairs
 * them.
 */
function byTitle(theirs: Field[], here: Field[]): Target['lined'] {
  const keyRewrite = new Map<string, string>()
  for (const [from, to] of suggested({ fields: theirs }, { fields: here })) if (to !== undefined) keyRewrite.set(from, to)
  return { fields: here, keyRewrite }
}

/**
 * An exercise nobody describes, as far as its first set says it
 * (`BackupImporter.target(for:)`). Several sets say it has sets, and weight
 * with reps almost certainly does.
 */
function madeUp(name: string, sets: SetRecord[], assisted: boolean): ExerciseRecord {
  const values = sets[0]?.values ?? []
  const types = values.map((value) => value.type)
  const weightTraining = types.includes('weight') && types.includes('reps')
  const tracksSets = sets.length > 1 || weightTraining
  return {
    name,
    category: tracksSets ? 'Strength' : '',
    muscleGroupNames: [],
    tracksSets,
    sides: weightTraining || sets.some((set) => set.side !== 'both') ? 'either' : 'both',
    offersAssistance: assisted,
    fields: values.map(({ key, label, type }) => (type === 'assistance' ? { key, label: 'Weight', type: 'weight' } : { key, label, type })),
  }
}
