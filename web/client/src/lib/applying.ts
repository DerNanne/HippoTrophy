import { dayKey, type Zone } from './calendar'
import type { Entry, ExerciseRef, LoggedSet, SyncDocument, Template, Workout } from './document'
import { isLater, same, shelved } from './merge'
import { syncDate, type SyncEntry, type SyncExercise, type SyncGym, type SyncOperation, type SyncTemplate, type SyncWorkout } from './sync'
import { measured } from './timedSets'
import { exerciseKey } from './training'

/** A change that does not fit what there is. Said to whoever made it. */
export class EditError extends Error {}

/** The records a save here can change, by their table. */
export type Kind = 'exercises' | 'machines' | 'gyms' | 'templates' | 'workouts'

export interface Making {
  /** When: the stamp of every record that changes. */
  at?: Date
  /** Where a planned day is a day. */
  zone?: Zone
  /**
   * The id of a record made here, by its kind and name. Whoever sends a save
   * again gives the same one again, or the record would be there twice.
   */
  idFor?: (record: string) => string
}

/**
 * The document with what one save changes: the way back from the view
 * (`backupView.ts`). The editors speak of names, numbers and moments, as a
 * backup does; here they are ids and days again.
 *
 * What the view does not show stays as it was: photos, what a workout has
 * from Apple Health, when a set was done and how it was timed. Only the
 * records the save is about get a stamp. What follows from it elsewhere —
 * the workouts at a gym that is gone — is the merge's to settle, and nobody
 * changed those.
 */
export function edited(document: SyncDocument, operations: SyncOperation[], making: Making = {}): SyncDocument {
  const draft = new Draft(document, making)
  for (const operation of operations) draft.apply(operation)
  return draft.finished()
}

class Draft {
  private readonly next: SyncDocument
  private readonly now: string
  private readonly zone: Zone
  private readonly idFor: (record: string) => string
  private order: string[] | undefined

  constructor(document: SyncDocument, { at = new Date(), zone = 'local', idFor = () => crypto.randomUUID() }: Making) {
    const { stamps } = document
    this.next = {
      ...document,
      exercises: { ...document.exercises }, machines: { ...document.machines }, gyms: { ...document.gyms },
      templates: { ...document.templates }, workouts: { ...document.workouts },
      stamps: {
        ...stamps,
        exercises: { ...stamps.exercises }, machines: { ...stamps.machines }, gyms: { ...stamps.gyms },
        templates: { ...stamps.templates }, workouts: { ...stamps.workouts },
      },
    }
    this.now = syncDate(at)
    this.zone = zone
    this.idFor = idFor
  }

  apply(operation: SyncOperation) {
    switch (operation.op) {
      case 'putTemplate':
        return this.put('templates', operation.template.id.toLowerCase(), this.template(operation.template))
      case 'deleteTemplate':
        return this.remove('templates', operation.id.toLowerCase())
      case 'orderTemplates':
        this.order = operation.ids.map((id) => id.toLowerCase())
        return
      case 'putWorkout':
        return this.put('workouts', operation.workout.id.toLowerCase(), this.workout(operation.workout))
      case 'deleteWorkout':
        return this.remove('workouts', operation.id.toLowerCase())
      case 'putExercise': {
        const id = this.idOf('exercises', operation.exercise, operation.base)
        return this.put('exercises', id, { ...exercise(operation.exercise), photo: this.next.exercises[id]?.photo })
      }
      case 'deleteExercise':
        return this.removeNamed('exercises', operation.base.name)
      case 'putGym': {
        const id = this.idOf('gyms', operation.gym, operation.base)
        return this.put('gyms', id, this.gym(operation.gym))
      }
      case 'deleteGym':
        return this.removeNamed('gyms', operation.base.name)
      case 'putMachine': {
        const id = this.idOf('machines', operation.machine, operation.base)
        return this.put('machines', id, { name: operation.machine.name, photo: this.next.machines[id]?.photo })
      }
      case 'deleteMachine':
        return this.removeNamed('machines', operation.base.name)
      case 'mergeExercise':
        throw new EditError('Exercises are merged on the iPhone.')
    }
  }

  finished(): SyncDocument {
    if (this.order) {
      const order = shelved(this.order, this.next)
      // A template made or restored stands first by itself. Saying so anyway
      // would be a new order, over one another device may have given.
      if (!same(order, shelved(this.next.templateOrder, this.next))) {
        this.next.templateOrder = order
        this.next.stamps.templateOrder = this.stamp(this.next.stamps.templateOrder)
      }
    }
    return this.next
  }

  // MARK: Records

  private put<K extends Kind>(kind: K, id: string, record: SyncDocument[K][string]) {
    const table = this.next[kind] as Record<string, SyncDocument[K][string]>
    if (same(table[id], record)) return
    table[id] = record
    const stamps: Record<string, string> = this.next.stamps[kind]
    stamps[id] = this.stamp(stamps[id])
  }

  private remove(kind: Kind, id: string) {
    delete this.next[kind][id]
    delete this.next.stamps[kind][id]
  }

  private removeNamed(kind: 'exercises' | 'gyms' | 'machines', name: string) {
    const id = this.find(kind, name)
    if (id !== undefined) this.remove(kind, id)
  }

  /** Now, but never before the change this one was made on: a clock may be behind. */
  private stamp(before: string | undefined): string {
    return isLater(before, this.now) ? before! : this.now
  }

  private find(kind: 'exercises' | 'gyms' | 'machines', name: string): string | undefined {
    const key = exerciseKey(name)
    return Object.keys(this.next[kind]).sort().find((id) => exerciseKey(this.next[kind][id]!.name) === key)
  }

  /** The record a change is made on, or a new one, whose name has to be free. */
  private idOf(kind: 'exercises' | 'gyms' | 'machines', record: { name: string }, base: { name: string } | undefined): string {
    const taken = this.find(kind, record.name)
    if (!base) {
      if (taken !== undefined) throw new EditError(`There is one named “${record.name}” already.`)
      return this.idFor(`${kind}/${exerciseKey(record.name)}`)
    }
    const id = this.find(kind, base.name)
    if (id === undefined) throw new EditError(`“${base.name}” is not there any more.`)
    if (taken !== undefined && taken !== id) throw new EditError(`There is one named “${record.name}” already.`)
    return id
  }

  private known(kind: 'gyms' | 'machines', name: string): string {
    const id = this.find(kind, name)
    if (id === undefined) throw new EditError(`“${name}” is not there any more.`)
    return id
  }

  private gym({ name, machines }: SyncGym) {
    return { name, machines: [...new Set(machines.map((machine) => this.known('machines', machine)))].sort() }
  }

  // MARK: Templates and workouts

  private template(template: SyncTemplate): Template {
    const id = template.id.toLowerCase()
    return {
      name: template.name,
      notes: template.notes,
      gym: template.gym === undefined ? undefined : this.known('gyms', template.gym),
      plannedFor: template.plannedFor === undefined ? undefined : dayKey(new Date(template.plannedFor), this.zone),
      deletedAt: template.deletedAt,
      exercises: this.entries(template.exercises, id),
    }
  }

  private workout(workout: SyncWorkout): Workout {
    const id = workout.id.toLowerCase()
    return {
      name: workout.name,
      date: workout.date,
      notes: workout.notes,
      durationSeconds: workout.durationSeconds,
      gym: workout.gym === undefined ? undefined : this.known('gyms', workout.gym),
      healthImport: this.next.workouts[id]?.healthImport,
      exercises: this.entries(workout.exercises, id),
    }
  }

  private entries(entries: SyncEntry[], session: string): Entry[] {
    const before = (this.next.workouts[session] ?? this.next.templates[session])?.exercises ?? []
    const entriesBefore = new Map(before.map((entry) => [entry.id, entry]))
    const setsBefore = new Map(before.flatMap((entry) => entry.sets.map((set) => [set.id, set] as const)))
    // An id is one entry's or one set's in the whole document. The store
    // finds them by it, so one said twice would move from here to there.
    const taken = this.idsBesides(session)
    const idOf = (given: string | undefined) => {
      const id = given !== undefined && !taken.has(given.toLowerCase()) ? given.toLowerCase() : crypto.randomUUID()
      taken.add(id)
      return id
    }
    const supersets = new Map<number, string>()
    const superset = (group: number, first: string) => {
      const known = supersets.get(group) ?? entries
        .filter((entry) => entry.supersetGroup === group)
        .map((entry) => entriesBefore.get(entry.id?.toLowerCase() ?? '')?.superset)
        .find((id) => id !== undefined) ?? first
      supersets.set(group, known)
      return known
    }
    return entries.map((entry) => {
      const id = idOf(entry.id)
      return {
        id,
        ...this.exercise(entry),
        notes: entry.notes,
        instructions: entry.instructions,
        mode: entry.mode,
        assistance: entry.assistance,
        effortScale: entry.effortScale,
        superset: entry.supersetGroup === undefined ? undefined : superset(entry.supersetGroup, id),
        machine: entry.machine === undefined ? undefined : this.known('machines', entry.machine),
        startSide: entry.startSide,
        sets: this.sets(entry, setsBefore, idOf, this.next.measurements[session]?.heartRate),
      }
    })
  }

  /** Which exercise it is of, and its name where the exercise does not say it. */
  private exercise(entry: SyncEntry): { exercise: ExerciseRef; name?: string } {
    if (entry.catalogKey !== undefined) return { exercise: { catalog: entry.catalogKey }, name: entry.exercise }
    const own = entry.own ?? this.find('exercises', entry.exercise)
    if (own === undefined) throw new EditError(`“${entry.exercise}” is not there any more.`)
    return { exercise: { own }, name: this.next.exercises[own]?.name === entry.exercise ? undefined : entry.exercise }
  }

  /** The sets in the order the app reads them: the first of each side, the second of each side, … */
  private sets(
    entry: SyncEntry, before: Map<string, LoggedSet>, idOf: (given: string | undefined) => string,
    heartRate: Parameters<typeof measured>[1],
  ): LoggedSet[] {
    const counted = new Map<string, number>()
    return entry.sets
      .map((given) => {
        const number = (counted.get(given.side) ?? 0) + 1
        counted.set(given.side, number)
        const id = idOf(given.id)
        const old = before.get(id)
        const kept = old?.done && given.done ? { doneAt: old.doneAt, timing: old.timing } : {}
        const set: LoggedSet = {
          id,
          side: given.side,
          effort: given.effort,
          supersetPosition: given.supersetPosition,
          sideOrder: given.sideOrder,
          done: given.done,
          ...kept,
          values: given.values.map(({ key, label, type, text, number }) => ({ key, label, type, text, number })),
        }
        return { number, set: old && duration(old) !== duration(set) ? measured(set, heartRate) : set }
      })
      .sort((a, b) => a.number - b.number || (a.set.side < b.set.side ? -1 : a.set.side > b.set.side ? 1 : 0))
      .map(({ set }) => set)
  }

  private idsBesides(session: string): Set<string> {
    const ids = new Set<string>()
    for (const table of [this.next.templates, this.next.workouts]) {
      for (const [id, { exercises }] of Object.entries(table)) {
        if (id === session) continue
        for (const entry of exercises) {
          ids.add(entry.id)
          for (const set of entry.sets) ids.add(set.id)
        }
      }
    }
    return ids
  }
}

function exercise(exercise: SyncExercise) {
  return {
    name: exercise.name,
    category: exercise.category,
    muscleGroupNames: exercise.muscleGroupNames,
    secondaryMuscleGroupNames: exercise.secondaryMuscleGroupNames,
    tracksSets: exercise.tracksSets,
    sides: exercise.sides,
    offersAssistance: exercise.offersAssistance,
    fields: exercise.fields.map(({ key, label, type }) => ({ key, label, type })),
    restSeconds: exercise.restSeconds,
  }
}

function duration(set: LoggedSet): number | undefined {
  return set.values.find((value) => value.type === 'time')?.number
}
