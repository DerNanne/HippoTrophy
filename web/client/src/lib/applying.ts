import { dayKey } from './calendar'
import type { Entry, ExerciseRef, LoggedSet, SyncDocument, Template, Workout } from './document'
import { Draft, EditError, inReadingOrder, type Making, type Named } from './draft'
import { shapeOf } from './contents'
import { aligned, entryFit, sureMoves } from './fitting'
import { same } from './merge'
import { mappingOf, merge } from './merging'
import { type SyncEntry, type SyncExercise, type SyncGym, type SyncOperation, type SyncTemplate, type SyncWorkout } from './sync'
import { measured } from './timedSets'
import { exerciseKey } from './training'

export { EditError, type Making } from './draft'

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
  const edits = new Edits(document, making)
  for (const operation of operations) edits.apply(operation)
  return edits.finished()
}

class Edits extends Draft {
  apply(operation: SyncOperation) {
    switch (operation.op) {
      case 'putTemplate':
        return this.put('templates', operation.template.id.toLowerCase(), this.template(operation.template))
      case 'deleteTemplate':
        return this.remove('templates', operation.id.toLowerCase())
      case 'orderTemplates':
        return this.putOrder(operation.ids.map((id) => id.toLowerCase()))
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
        return this.mergeExercise(operation)
    }
  }

  // MARK: Records

  private removeNamed(kind: Named, name: string) {
    const id = this.find(kind, name)
    if (id !== undefined) this.remove(kind, id)
  }

  /** The record a change is made on, or a new one, whose name has to be free. */
  private idOf(kind: Named, record: { name: string }, base: { name: string } | undefined): string {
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

  /**
   * One own exercise folded into another, or into a catalog exercise, as the
   * app does it (`ExerciseMerging.merge`): what was logged with it becomes
   * the other's, value by value, and it is gone. The entries are written
   * anew here; the document's redirects are the merge's alone to make.
   */
  private mergeExercise({ base, into, fields }: Extract<SyncOperation, { op: 'mergeExercise' }>) {
    const id = this.find('exercises', base.name)
    if (id === undefined) {
      // Merged already, by a save whose answer got lost.
      if (!this.isLoggedWithout(base.name)) return
      throw new EditError(`“${base.name}” is not there any more.`)
    }
    const source = this.next.exercises[id]!
    const { catalogKey } = into
    const own = catalogKey === undefined ? this.find('exercises', into.exercise.name) : undefined
    const target = catalogKey === undefined ? this.next.exercises[own ?? ''] : this.next.catalog.exercises[catalogKey]
    if (!target || own === id) throw new EditError(`“${into.exercise.name}” is not there any more.`)
    // Which field goes where was said about the two as they were then.
    for (const [now, then] of [[source, base], [target, into.exercise]] as const) {
      if (!same(shapeOf(now), shapeOf(then))) throw new EditError(`How “${now.name}” logs its sets was changed in the meantime.`)
    }
    const result = merge(source, target, mappingOf(fields), catalogKey !== undefined)
    if ('problem' in result) throw new EditError(result.problem)
    const { exercise: { fields: merged }, keyRewrite } = result.merged

    const moved = (entry: Entry): Entry => {
      if (entry.exercise.own !== id) return entry
      const { name: _, ...rest } = entry
      const assisted = entry.assistance !== 'unassisted'
      const moves = sureMoves(entryFit(entry.sets, merged, source.fields, keyRewrite, true))
      return {
        ...rest,
        exercise: catalogKey === undefined ? { own: own! } : { catalog: catalogKey },
        ...(catalogKey === undefined ? {} : { name: target.name }),
        sets: entry.sets.map((set) => ({ ...set, values: aligned(set.values, merged, moves, assisted) })),
      }
    }
    for (const [session, template] of Object.entries(this.next.templates)) {
      this.put('templates', session, { ...template, exercises: template.exercises.map(moved) })
    }
    for (const [session, workout] of Object.entries(this.next.workouts)) {
      this.put('workouts', session, { ...workout, exercises: workout.exercises.map(moved) })
    }
    if (own !== undefined) {
      const known = this.next.exercises[own]!
      // The target keeps its own picture; only one without takes the other's.
      this.put('exercises', own, { ...known, fields: merged, photo: known.photo ?? source.photo })
    }
    this.remove('exercises', id)
  }

  /** Whether something is logged under this name with an own exercise that is gone. */
  private isLoggedWithout(name: string): boolean {
    return [...Object.values(this.next.templates), ...Object.values(this.next.workouts)].some(({ exercises }) =>
      exercises.some((entry) =>
        entry.exercise.own !== undefined && this.next.exercises[entry.exercise.own] === undefined && exerciseKey(entry.name ?? '') === exerciseKey(name),
      ),
    )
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

  private sets(
    entry: SyncEntry, before: Map<string, LoggedSet>, idOf: (given: string | undefined) => string,
    heartRate: Parameters<typeof measured>[1],
  ): LoggedSet[] {
    return inReadingOrder(
      entry.sets.map((given) => {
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
        return old && duration(old) !== duration(set) ? measured(set, heartRate) : set
      }),
    )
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
