import { readBackup, type BackupFile, type EntryRecord, type ExerciseRecord, type SetRecord, type TemplateRecord, type WorkoutRecord } from './backup'
import { dayKey } from './calendar'
import type { Entry, ExerciseRef, Field, LoggedSet, Photo, SyncDocument } from './document'
import { Draft, inReadingOrder, type Making, type Named } from './draft'
import { effortLabel } from './effort'
import { aligned, entryFit, freeKey, ownPlace, shape, type Moves, type Place } from './fitting'
import { count } from './format'
import { answered, isFiledOtherwise, loggedQuestion, meant, planImport, sureRewrite, type ImportChoice, type ImportPlan, type Item, type Question } from './importPlan'
import { same } from './merge'
import { merge, suggested } from './merging'
import { sound } from './soundBackup'
import { category, exerciseKey, identity, muscle } from './training'

export type { ImportChoice } from './importPlan'

/**
 * A backup brought into the document all devices share, as the app's import
 * brings one into its store (`ImportPlanner`, `BackupImporter`): what is
 * there stays, what is not is added. A workout or a template is known by its
 * id, a catalog exercise by its key; an own exercise, a gym and a machine by
 * their name.
 *
 * What only the user can say is in the plan's questions (`importPlan.ts`),
 * and the answers in the choice. Without one nobody guesses: the exercise
 * stays the user's own. Where the app would ask whose category or muscles an
 * own exercise keeps, the answer is always the one it suggests: mine.
 */
export function broughtIn(document: SyncDocument, { file, photos }: Arriving, choice: ImportChoice, making: Making = {}): Brought {
  return new Arrival(document, file, photos, choice, making).unpacked()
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
  /** What happens to the file's exercises, and what the user has to say first. */
  plan: ImportPlan
  /** Exercises of the file's own that are here and filed otherwise: they stay as they are here. */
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
  /** The fields the file describes it with, and where they went; none where it does not. */
  source: Field[]
  keyRewrite: Map<string, string>
  isDescribed: boolean
}

class Arrival extends Draft {
  private readonly added: Brought['added'] = { workouts: 0, templates: 0, exercises: 0, gyms: 0, machines: 0, photos: 0 }
  private readonly known: Brought['known'] = { workouts: 0, templates: 0, exercises: 0 }
  private readonly differing: string[] = []
  private photosMissing = 0
  private readonly plan: ImportPlan
  private readonly questions: Map<string, Question>
  /** By what the file's exercise is (`identity`). */
  private readonly targets = new Map<string, Target>()

  constructor(
    private readonly before: SyncDocument,
    private readonly file: BackupFile,
    private readonly photos: Map<string, string>,
    private readonly choice: ImportChoice,
    making: Making,
  ) {
    super(before, making)
    this.plan = planImport(before, file, choice)
    this.questions = new Map(this.plan.questions.map((question) => [question.id, question]))
  }

  unpacked(): Brought {
    for (const item of this.plan.items) this.targets.set(item.id, this.bringExercise(item))
    // Gyms and machines come along with anything.
    for (const { name, photo, photoFraming } of this.file.machines ?? []) this.bringMachine(name, photo, photoFraming)
    for (const { name, machines } of this.file.gyms ?? []) this.bringGym(name, machines)
    if (this.choice.workouts) for (const workout of this.file.workouts ?? []) this.bringWorkout(workout)
    if (this.choice.templates) this.bringTemplates(this.file.templates ?? [])
    const { added, known, differing, photosMissing, plan } = this
    const document = this.finished()
    return { document, added, known, plan, differing, photosMissing, changes: !same(document.stamps, this.before.stamps) }
  }

  // MARK: Exercises

  private bringExercise(item: Item): Target {
    const { id, record } = item
    // Every device has the catalog: one of those found is no news.
    if (record.catalogKey === undefined && (item.comes === 'same' || item.comes === 'merge')) this.known.exercises += 1
    switch (item.comes) {
      case 'new':
        if (record.catalogKey === undefined) return this.settle(record)
        // Of a newer catalog than the one here: the iPhone brings the exercise, the file says what it logs.
        this.adoptRest(record, record.catalogKey)
        return { ref: { catalog: record.catalogKey }, source: record.fields, keyRewrite: sureRewrite(record.fields, record.fields), isDescribed: true }
      case 'same':
        return this.same(record, item.here.ref)
      case 'catalog':
        return this.choice.keepsOwn?.includes(id) ? this.settle(record) : this.same(record, item.here.ref)
      case 'asked': {
        const question = `exercise/${id}`
        const keyRewrite = answered(this.questions.get(question), this.choice.answers?.[question], record.fields, item.places)
        return keyRewrite ? { ...this.same(record, item.here.ref), keyRewrite } : this.settle(record)
      }
      case 'own':
      case 'another':
        return this.settle(record)
      case 'merge':
        return this.settle({ ...record, name: this.choice.renames?.[id]?.trim() || record.name })
    }
  }

  /** The exercise here that is the file's: a rest or a photo it lacks comes from there. */
  private same(record: ExerciseRecord, ref: ExerciseRef): Target {
    if (this.choice.exercises) {
      if (ref.catalog !== undefined) this.adoptRest(record, ref.catalog)
      else {
        const here = this.next.exercises[ref.own]!
        if (isFiledOtherwise(record, here) || here.sides !== record.sides || here.offersAssistance !== (record.offersAssistance ?? false) || !same(here.fields.map(shape), record.fields.map(shape))) {
          this.differing.push(record.name)
        }
        this.adoptDetails(record, ref.own)
      }
    }
    return { ref, source: record.fields, keyRewrite: sureRewrite(record.fields, this.exerciseAt(ref).fields), isDescribed: true }
  }

  private adoptDetails(record: ExerciseRecord, own: string) {
    if (!this.choice.exercises) return
    const here = this.next.exercises[own]!
    this.put('exercises', own, {
      ...here, restSeconds: here.restSeconds ?? record.restSeconds, photo: here.photo ?? this.photo(record.photo, record.photoFraming),
    })
  }

  /** A rest is how somebody trains an exercise: one set here stays, and one that is missing comes from the file. */
  private adoptRest({ restSeconds }: ExerciseRecord, catalogKey: string) {
    const setting = this.next.catalogSettings[catalogKey]
    if (this.choice.exercises && restSeconds !== undefined && setting?.restSeconds === undefined) {
      this.put('catalogSettings', catalogKey, { ...setting, restSeconds })
    }
  }

  /** The user's own exercise that this one is from now on (`ExerciseShelf.settle`): new, or the one of its name with the fields it lacks. */
  private settle(record: ExerciseRecord): Target {
    const ids = Object.keys(this.next.exercises).sort()
    const place = ownPlace(record, ids.map((id) => this.next.exercises[id]!))
    const own = place.index === undefined ? undefined : ids[place.index]!
    if (own === undefined) {
      return { ref: { own: this.add({ ...record, name: place.name }) }, source: record.fields, keyRewrite: sureRewrite(record.fields, record.fields), isDescribed: true }
    }
    const here = this.next.exercises[own]!
    const theirs = { ...here, ...record, secondaryMuscleGroupNames: [], offersAssistance: false }
    const result = merge(theirs, here, suggested(record, here), false)
    if ('problem' in result) throw new Error(result.problem)
    this.put('exercises', own, { ...here, fields: result.merged.exercise.fields })
    this.adoptDetails(record, own)
    return { ref: { own }, source: record.fields, keyRewrite: result.merged.keyRewrite, isDescribed: true }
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

  /** The exercise as it is here; for one of a newer catalog, as far as the file says it. */
  private exerciseAt(ref: ExerciseRef): Omit<ExerciseRecord, 'photo'> {
    if (ref.own !== undefined) return this.next.exercises[ref.own]!
    return this.next.catalog.exercises[ref.catalog] ?? this.plan.items.find(({ record }) => record.catalogKey === ref.catalog)!.record
  }

  /**
   * What an entry of the file hangs on here, before its values are looked
   * at: what the file describes, or else the exercise of its name. Where
   * there is none, one is made up from the first set, so that no entry is
   * left without.
   */
  private target({ exercise, catalogKey, sets, assistance = 'unassisted' }: EntryRecord): Target {
    const id = identity(exercise, catalogKey)
    const known = this.targets.get(id)
    if (known) return known
    const undescribed = { source: [], keyRewrite: new Map<string, string>(), isDescribed: false }
    const ref = meant(this.next, exercise, catalogKey) ?? this.settle(madeUp(exercise, sets, assistance !== 'unassisted')).ref
    const target = { ref, ...undescribed }
    this.targets.set(id, target)
    return target
  }

  /**
   * Hangs an entry on its exercise with every value under a field of its
   * own, or, where that has none for one of them, on an own exercise of its
   * name that has (`ExerciseShelf.hang`).
   */
  private hung(entry: EntryRecord): { ref: ExerciseRef; name: string; fields: Field[]; moves: Moves } {
    const target = this.target(entry)
    const here = this.exerciseAt(target.ref)
    const { logged, places } = entryFit(entry.sets, here.fields, target.source, target.keyRewrite, entry.catalogKey === undefined)
    const moves = (rewrite: Map<string, string>, fields = logged.fields): Moves => new Map(fields.map(({ key }, index) => [logged.ids[index]!, rewrite.get(key)!]))
    const sure = new Map(logged.fields.flatMap(({ key }, index) => (places[index]!.place === 'sure' ? [[key, places[index]!.keys[0]!] as const] : [])))
    // Several sets of what the catalog has logged once: only where nothing
    // but the entry says what it is.
    const fitsSets = here.tracksSets || target.isDescribed || entry.catalogKey !== undefined || entry.sets.length < 2
    const question = target.ref.catalog === undefined ? '' : loggedQuestion(target.ref.catalog)
    const rewrite = sure.size === logged.fields.length ? sure : answered(this.questions.get(question), this.choice.answers?.[question], logged.fields, places)
    if (fitsSets && rewrite) return { ref: target.ref, name: here.name, fields: here.fields, moves: moves(rewrite) }

    const wanted = target.ref.catalog === undefined ? asCalledHere(logged.fields, places, here.fields) : logged.fields
    const { catalogKey: _, ...record } = { ...here, catalogKey: undefined }
    const restSeconds = target.ref.catalog === undefined ? here.restSeconds : this.next.catalogSettings[target.ref.catalog]?.restSeconds
    const settled = this.settle({ ...record, restSeconds, photo: undefined, fields: wanted, tracksSets: here.tracksSets || !fitsSets })
    const { name, fields } = this.exerciseAt(settled.ref)
    return { ref: settled.ref, name, fields, moves: moves(settled.keyRewrite, wanted) }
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
      const target = this.hung(entry)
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

function brought(set: SetRecord, { effortScale, supersetGroup }: EntryRecord, { fields, moves }: { fields: Field[]; moves: Moves }, assisted: boolean): LoggedSet {
  const { side, effort, supersetPosition, sideOrder, done = true, doneAt, timing, values } = set
  return {
    id: crypto.randomUUID(),
    side,
    // One the scale cannot hold says nothing.
    effort: effortLabel(effortScale, effort) === undefined ? undefined : effort,
    supersetPosition: supersetGroup === undefined ? undefined : supersetPosition,
    sideOrder, done, doneAt, timing,
    values: aligned(values, fields, moves, assisted),
  }
}

/** What has a field here goes along as that, whatever it was called; the others under keys of their own. */
function asCalledHere(fields: Field[], places: Place[], here: Field[]): Field[] {
  const taken = here.map(({ key }) => key)
  const called = fields.map((field, index) => (places[index]!.place === 'sure' ? here.find(({ key }) => key === places[index]!.keys[0]) ?? field : field))
  places.forEach(({ place }, index) => {
    const field = called[index]!
    if (place === 'sure' || !taken.includes(field.key)) return
    called[index] = { ...field, key: freeKey(taken.length + 1, new Set([...taken, ...called.map(({ key }) => key)])) }
  })
  return called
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
