import { readFileSync } from 'node:fs'
import { describe, expect, test } from 'vitest'
import { edited, EditError, type Making } from '../src/lib/applying'
import { backupView } from '../src/lib/backupView'
import type { SyncDocument } from '../src/lib/document'
import {
  addEntry, addSet, exerciseOf, moveEntry, newEntry, newTemplate, newWorkout, removeEntry, removeSet, setDone, setValue,
} from '../src/lib/editing'
import { stateOf } from '../src/lib/inbox'
import { plannedCopy } from '../src/lib/planning'
import { inboxFile, type SyncEntry, type SyncOperation, type SyncTemplate, type SyncWorkout } from '../src/lib/sync'
import { restored } from '../src/lib/trash'
import { emptyDocument, sample } from './documents'

/** The way back from the view: what the editors make of it, in the document again. */

const at = new Date('2026-12-20T10:00:00Z')
const now = '2026-12-20T10:00:00Z'
const seen = (document: SyncDocument) => {
  const file = backupView(document, at, 'utc')
  return { file, ...stateOf(file) }
}
const save = (document: SyncDocument, operations: SyncOperation[], making: Making = {}) => edited(document, operations, { at, zone: 'utc', ...making })
const document = sample()
const view = seen(document)

const workoutId = (name: string) => Object.entries(document.workouts).find(([, w]) => w.name === name)![0]
const templateId = (name: string) => Object.entries(document.templates).find(([, t]) => t.name === name && !t.deletedAt && !t.plannedFor)![0]
const shown = (id: string) => (view.workouts.get(id.toUpperCase()) ?? view.templates.get(id.toUpperCase()))!
const change = (id: string, by: (session: SyncWorkout) => SyncWorkout) => {
  const base = shown(id) as SyncWorkout
  return save(document, [{ op: 'putWorkout', workout: by(base), base }]).workouts[id]!
}
const changeTemplate = (id: string, by: (session: SyncTemplate) => SyncTemplate) => {
  const base = shown(id) as SyncTemplate
  return save(document, [{ op: 'putTemplate', template: by(base), base }]).templates[id]!
}

/** The tables a save touched, record by record. */
function changes(before: SyncDocument, after: SyncDocument): string[] {
  return (['exercises', 'machines', 'gyms', 'templates', 'workouts', 'measurements', 'catalogSettings'] as const).flatMap((kind) =>
    [...new Set([...Object.keys(before[kind]), ...Object.keys(after[kind])])]
      .filter((id) => JSON.stringify(before[kind][id]) !== JSON.stringify(after[kind][id]))
      .map((id) => `${kind}/${id}`),
  )
}

describe('there and back', () => {
  // The sample has everything the app knows: what one of these lost, a save would lose.
  test('everything saved as it is shown is the document it came from', () => {
    const operations: SyncOperation[] = [
      ...[...view.workouts.values()].map((workout): SyncOperation => ({ op: 'putWorkout', workout, base: workout })),
      ...[...view.templates.values()].map((template): SyncOperation => ({ op: 'putTemplate', template, base: template })),
      ...[...view.exercises.values()].map((exercise): SyncOperation => ({ op: 'putExercise', exercise, base: exercise })),
      ...[...view.gyms.values()].map((gym): SyncOperation => ({ op: 'putGym', gym, base: gym })),
      ...[...view.machines.values()].map((machine): SyncOperation => ({ op: 'putMachine', machine, base: machine })),
      { op: 'orderTemplates', ids: view.order },
    ]
    expect(operations.length).toBeGreaterThan(30)
    expect(save(document, operations)).toEqual(document)
  })

  test('and nothing given is changed', () => {
    const before = JSON.stringify(document)
    const id = workoutId('Push A')
    const base = shown(id) as SyncWorkout
    save(document, [{ op: 'putWorkout', workout: { ...base, name: 'Other' }, base }, { op: 'deleteTemplate', id: view.order[0]!, base: view.templates.get(view.order[0]!)! }])
    expect(JSON.stringify(document)).toBe(before)
  })

  test('a planned day is the day it was, wherever the reader is at home', () => {
    const here = stateOf(backupView(document, at, 'local'))
    const templates = [...here.templates.values()].filter((t) => t.plannedFor)
    expect(templates.length).toBeGreaterThan(0)
    const after = edited(document, templates.map((template) => ({ op: 'putTemplate', template, base: template })), { at })
    expect(after).toEqual(document)
  })
})

describe('a change', () => {
  test('is one record with one stamp', () => {
    const id = workoutId('Push A')
    const base = shown(id) as SyncWorkout
    const after = save(document, [{ op: 'putWorkout', workout: { ...base, name: 'Push, heavy' }, base }])
    expect(changes(document, after)).toEqual([`workouts/${id}`])
    expect(after.workouts[id]).toEqual({ ...document.workouts[id], name: 'Push, heavy' })
    expect(after.stamps).toEqual({ ...document.stamps, workouts: { ...document.stamps.workouts, [id]: now } })
  })

  test('is never older than what it was made on', () => {
    const id = workoutId('Push A')
    const ahead = { ...document, stamps: { ...document.stamps, workouts: { ...document.stamps.workouts, [id]: '2027-01-01T00:00:00Z' } } }
    const base = shown(id) as SyncWorkout
    const after = save(ahead, [{ op: 'putWorkout', workout: { ...base, name: 'Push, heavy' }, base }])
    expect(after.stamps.workouts[id]).toBe('2027-01-01T00:00:00Z')
  })

  test('leaves what the view does not show', () => {
    const withPhoto = Object.entries(document.exercises).find(([, e]) => e.photo)!
    const base = view.exercises.get(withPhoto[1].name.toLowerCase())!
    const after = save(document, [{ op: 'putExercise', exercise: { ...base, name: 'Boulders' }, base }])
    expect(after.exercises[withPhoto[0]]).toEqual({ ...withPhoto[1], name: 'Boulders' })

    const machine = Object.entries(document.machines).find(([, m]) => m.photo)!
    const renamed = save(document, [{ op: 'putMachine', machine: { name: 'Black One' }, base: { name: machine[1].name } }])
    expect(renamed.machines[machine[0]]).toEqual({ ...machine[1], name: 'Black One' })

    const imported = Object.entries(document.workouts).find(([, w]) => w.healthImport)!
    expect(change(imported[0], (w) => ({ ...w, notes: 'Windy' }))).toEqual({ ...imported[1], notes: 'Windy' })
  })

  test('to another exercise, gym or machine finds it by name, whatever its case', () => {
    const gym = Object.entries(document.gyms)[0]!
    const id = workoutId('Push A')
    expect(change(id, (w) => ({ ...w, gym: gym[1].name.toUpperCase() })).gym).toBe(gym[0])
    expect(() => change(id, (w) => ({ ...w, gym: 'Nowhere' }))).toThrowError(EditError)
  })
})

describe('the sets', () => {
  const id = workoutId('Push A')
  const timed = document.workouts[id]!.exercises.findIndex((e) => e.sets.some((s) => s.timing))
  const at0 = (by: (entry: SyncEntry) => SyncEntry, place = timed) => (w: SyncWorkout): SyncWorkout => ({
    ...w, exercises: w.exercises.map((e, i) => (i === place ? by(e) : e)),
  })

  test('keep when they were done and how they were timed', () => {
    const before = document.workouts[id]!.exercises[timed]!.sets[0]!
    const after = change(id, at0((e) => setValue(e, 0, 1, { number: 0.7 }))).exercises[timed]!.sets[0]!
    expect(after).toEqual({ ...before, values: before.values.map((v, i) => (i === 1 ? { ...v, number: 0.7 } : v)) })
    expect(after.doneAt).toBeDefined()
    expect(after.timing).toBeDefined()
  })

  test('lose it with the tick, and a new one never has it', () => {
    const undone = change(id, at0((e) => setDone(e, 0, false))).exercises[timed]!.sets[0]!
    expect(undone.done).toBe(false)
    expect(undone.doneAt).toBeUndefined()
    expect(undone.timing).toBeUndefined()
    const added = change(id, at0((e) => addSet(e, exerciseOf(e, view.file), true))).exercises[timed]!.sets
    expect(added).toHaveLength(document.workouts[id]!.exercises[timed]!.sets.length + 1)
    expect(added.at(-1)!.done).toBe(true)
    expect(added.at(-1)!.doneAt).toBeUndefined()
    expect(added.at(-1)!.timing).toBeUndefined()
  })

  test('take their heart rate along when the duration is corrected', () => {
    // Its clock ran from 16:00:05, stood still from 16:01:05 to 16:01:25; a value every ten seconds from the start on.
    const corrected = change(id, at0((e) => setValue(e, 0, 0, { number: 30 }))).exercises[timed]!.sets[0]!
    expect(corrected.timing).toMatchObject({ seconds: 100, heartRate: 96 })
    expect(corrected.values.find((v) => v.type === 'heartRate')!.number).toBe(96)
  })

  test('one removed takes nobody else’s time', () => {
    const two = change(id, at0((e) => removeSet(addSet(e, undefined, true), 0))).exercises[timed]!.sets
    expect(two.at(-1)!.doneAt).toBeUndefined()
    expect(two.map((s) => s.id)).not.toContain(document.workouts[id]!.exercises[timed]!.sets[0]!.id)
  })

  test('stand as the app reads them: the first of each side, then the second', () => {
    const doc = emptyDocument()
    const set = (id: string, side: string) => ({ id, side, done: true, values: [] })
    const base: SyncWorkout = {
      id: 'W1', name: 'Legs', date: now, notes: '',
      exercises: [{ exercise: 'Split Squat', catalogKey: 'split-squat', notes: '', instructions: '', mode: 'perSide', assistance: 'unassisted', effortScale: 'off',
        sets: [set('a', 'right'), set('b', 'left'), set('c', 'left'), set('d', 'right')] }],
    }
    const after = save(doc, [{ op: 'putWorkout', workout: base }])
    expect(after.workouts.w1!.exercises[0]!.sets.map((s) => s.id)).toEqual(['b', 'a', 'c', 'd'])
  })
})

describe('the entries', () => {
  test('are the same ones after a move', () => {
    const id = templateId('Push Day')
    const after = changeTemplate(id, (t) => moveEntry(t, 0, 1))
    const before = document.templates[id]!.exercises
    expect(after.exercises.map((e) => e.id)).toEqual([before[1]!, before[2]!, before[0]!, ...before.slice(3)].map((e) => e.id))
    expect([...after.exercises].sort((a, b) => a.id.localeCompare(b.id))).toEqual([...before].sort((a, b) => a.id.localeCompare(b.id)))
  })

  test('of a superset stay one, and the partner left behind is none', () => {
    const id = templateId('Push Day')
    const before = document.templates[id]!.exercises
    const [first, second] = [before[1]!, before[3]!].map((e) => e.superset!)
    expect(first).not.toBe(second)
    const after = changeTemplate(id, (t) => removeEntry(t, 1))
    expect(after.exercises.map((e) => e.superset)).toEqual([undefined, undefined, second, second, undefined, undefined])
  })

  test('added are of the exercise that was picked', () => {
    const id = templateId('Blank')
    const own = view.file.exercises!.find((e) => !e.catalogKey)!
    const fromCatalog = view.file.exercises!.find((e) => e.catalogKey)!
    const after = changeTemplate(id, (t) => addEntry(addEntry(t, newEntry(own, view.file)), newEntry(fromCatalog, view.file)))
    const ownId = Object.entries(document.exercises).find(([, e]) => e.name === own.name)![0]
    expect(after.exercises.map((e) => [e.exercise, e.name])).toEqual([[{ own: ownId }, undefined], [{ catalog: fromCatalog.catalogKey }, fromCatalog.name]])
    expect(() => changeTemplate(id, (t) => addEntry(t, newEntry({ ...own, name: 'Made Up' }, view.file)))).toThrowError(/Made Up/)
  })

  test('of an exercise that is gone stay its, beside a new one of that name', () => {
    const doc = emptyDocument()
    const push = { category: 'Strength', muscleGroupNames: [], secondaryMuscleGroupNames: [], tracksSets: true, sides: 'both', offersAssistance: false, fields: [] }
    doc.exercises.new = { name: 'Sled Push', ...push }
    doc.workouts.w1 = { name: 'Legs', date: now, notes: '', exercises: [
      { id: 'n1', exercise: { own: 'gone' }, name: 'Sled Push', notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off', sets: [] },
    ] }
    const base = seen(doc).workouts.get('W1')!
    const after = save(doc, [{ op: 'putWorkout', workout: { ...base, notes: 'Hot' }, base }]).workouts.w1!
    expect(after.exercises).toEqual(doc.workouts.w1.exercises)
  })

  test('of a planned copy are its own, down to the superset', () => {
    const id = templateId('Push Day')
    const copy = plannedCopy(shown(id) as SyncTemplate, at, 'utc')
    const after = save(document, [{ op: 'putTemplate', template: copy }])
    const [one, other] = [document.templates[id]!, after.templates[copy.id.toLowerCase()]!]
    expect(other.plannedFor).toBe('2026-12-20')
    const ids = (entries: typeof one.exercises) => entries.flatMap((e) => [e.id, ...e.sets.map((s) => s.id), ...(e.superset ? [e.superset] : [])])
    expect(ids(other.exercises).filter((x) => ids(one.exercises).includes(x))).toEqual([])
    const groups = (entries: typeof one.exercises) => entries.map((e) => (e.superset ? entries.findIndex((x) => x.superset === e.superset) : undefined))
    expect(groups(other.exercises)).toEqual(groups(one.exercises))
    // Saved again, after an answer that was lost, it is the same copy.
    expect(save(document, [{ op: 'putTemplate', template: copy }])).toEqual(after)
  })

  test('never carry an id another workout has', () => {
    const [one, other] = [shown(workoutId('Push A')) as SyncWorkout, newWorkout(at)]
    const after = save(document, [{ op: 'putWorkout', workout: { ...other, exercises: one.exercises } }]).workouts[other.id.toLowerCase()]!
    const before = document.workouts[workoutId('Push A')]!
    expect(after.exercises).toHaveLength(before.exercises.length)
    expect(after.exercises.map((e) => e.id).filter((id) => before.exercises.some((e) => e.id === id))).toEqual([])
  })
})

describe('templates on the shelf', () => {
  test('a new one leaves the order alone: it stands first by itself', () => {
    const template = newTemplate('Arms')
    const after = save(document, [{ op: 'putTemplate', template }])
    expect(changes(document, after)).toEqual([`templates/${template.id.toLowerCase()}`])
    expect(after.templateOrder).toEqual(document.templateOrder)
    expect(after.stamps.templateOrder).toBe(document.stamps.templateOrder)
  })

  test('nor does one that comes back', () => {
    const [id, base] = [...view.templates].find(([, t]) => t.deletedAt)!
    const after = save(document, [
      { op: 'putTemplate', template: restored(base, at, 'utc'), base },
      { op: 'orderTemplates', ids: [id, ...view.order.filter((other) => other !== id)] },
    ])
    expect(after.templates[id.toLowerCase()]!.deletedAt).toBeUndefined()
    expect(after.templateOrder).toEqual(document.templateOrder)
    expect(after.stamps.templateOrder).toBe(document.stamps.templateOrder)
  })

  test('a new order is one, without those in Recently Deleted', () => {
    const after = save(document, [{ op: 'orderTemplates', ids: [...view.order].reverse() }])
    expect(after.templateOrder).toEqual([...document.templateOrder].reverse())
    expect(after.stamps.templateOrder).toBe(now)
    expect(changes(document, after)).toEqual([])
  })
})

describe('gyms, machines and exercises', () => {
  test('a new one has the id that was asked for', () => {
    const asked: string[] = []
    const idFor = (record: string) => (asked.push(record), `id-${asked.length}`)
    const after = save(document, [
      { op: 'putMachine', machine: { name: 'Hack Squat' } },
      { op: 'putGym', gym: { name: 'Cellar', machines: ['Hack Squat', view.machines.values().next().value!.name] } },
    ], { idFor })
    expect(asked).toEqual(['machines/hack squat', 'gyms/cellar'])
    expect(after.machines['id-1']).toEqual({ name: 'Hack Squat' })
    expect(after.gyms['id-2']!.machines).toEqual([...after.gyms['id-2']!.machines].sort())
    expect(after.gyms['id-2']!.machines).toContain('id-1')
    expect(after.stamps.gyms['id-2']).toBe(now)
  })

  test('one name is one of them', () => {
    const [first, second] = [...view.machines.values()]
    expect(() => save(document, [{ op: 'putMachine', machine: { name: first!.name.toUpperCase() } }])).toThrowError(EditError)
    expect(() => save(document, [{ op: 'putMachine', machine: second!, base: first! }])).toThrowError(EditError)
    expect(() => save(document, [{ op: 'putMachine', machine: { name: 'X' }, base: { name: 'Gone' } }])).toThrowError(/Gone/)
    const recased = save(document, [{ op: 'putMachine', machine: { name: first!.name.toUpperCase() }, base: first! }])
    expect(Object.values(recased.machines).map((m) => m.name)).toContain(first!.name.toUpperCase())
  })

  test('a deleted one is gone with its stamp, and nothing else is touched', () => {
    const gym = Object.entries(document.gyms).find(([id]) => Object.values(document.workouts).some((w) => w.gym === id))!
    const base = [...view.gyms.values()].find((g) => g.name === gym[1].name)!
    const stamped = { ...document, stamps: { ...document.stamps, gyms: { [gym[0]]: '2026-09-01T00:00:00Z' } } }
    const after = save(stamped, [{ op: 'deleteGym', base }])
    expect(changes(stamped, after)).toEqual([`gyms/${gym[0]}`])
    expect(after.stamps.gyms).toEqual({})
  })
})

describe('merging exercises', () => {
  type Merge = Extract<SyncOperation, { op: 'mergeExercise' }>
  const cases = JSON.parse(readFileSync(new URL('../../../export/coverage-document-merges.json', import.meta.url), 'utf8')) as
    (Pick<SyncDocument, 'exercises' | 'templates' | 'workouts'> & { operation: Merge })[]
  const titled = cases.map((c) => [`${c.operation.base.name} into ${c.operation.into.exercise.name}`, c] as const)
  const idOf = (name: string) => Object.keys(document.exercises).find((id) => document.exercises[id]!.name === name)!

  test.each(titled)('%s, as the app does it', (_, { operation, exercises, templates, workouts }) => {
    const after = save(document, [operation])
    expect(after.exercises).toEqual(exercises)
    // What the app does not list it left alone.
    expect(after.templates).toEqual({ ...document.templates, ...templates })
    expect(after.workouts).toEqual({ ...document.workouts, ...workouts })
    expect(after.redirects).toEqual(document.redirects)
    expect(after.stamps.exercises[idOf(operation.base.name)]).toBeUndefined()
    for (const id of Object.keys(workouts)) expect(after.stamps.workouts[id]).toBe(now)
    for (const id of Object.keys(templates)) expect(after.stamps.templates[id]).toBe(now)
  })

  const { operation } = cases.find((c) => c.operation.into.catalogKey === undefined)!

  test('done already is nothing left to do: the answer to the first try got lost', () => {
    const gone = structuredClone(document)
    const id = idOf(operation.base.name)
    // As a deleted exercise is: what was logged with it goes by its name.
    for (const { exercises } of [...Object.values(gone.workouts), ...Object.values(gone.templates)]) {
      for (const entry of exercises) if (entry.exercise.own === id) entry.name = operation.base.name
    }
    delete gone.exercises[id]
    expect(() => save(gone, [operation])).toThrowError(/is not there any more/)
    const merged = save(document, [operation])
    expect(save(merged, [operation])).toEqual(merged)
  })

  test('help with the weight stays help', () => {
    const assisted = structuredClone(document)
    const id = idOf(operation.base.name)
    const entry = Object.values(assisted.workouts).flatMap((w) => w.exercises).find((e) => e.exercise.own === id && e.sets.length > 0)!
    const { key } = assisted.exercises[id]!.fields.find((f) => f.type === 'weight')!
    entry.assistance = 'machine'
    entry.sets[0]!.values = [{ key, label: 'Assist', type: 'assistance', number: 20 }]
    const moved = Object.values(save(assisted, [operation]).workouts).flatMap((w) => w.exercises).find((e) => e.id === entry.id)!
    expect(moved.exercise).toEqual({ own: idOf(operation.into.exercise.name) })
    expect(moved.sets[0]!.values.find((v) => v.number === 20)).toMatchObject({ label: 'Assist', type: 'assistance' })
  })

  test('is refused where one of the two logs something else by now', () => {
    for (const name of [operation.base.name, operation.into.exercise.name]) {
      const changed = structuredClone(document)
      const exercise = changed.exercises[idOf(name)]!
      exercise.fields = [...exercise.fields, { key: 'f99', label: 'Added', type: 'text' }]
      expect(() => save(changed, [operation]), name).toThrowError(/was changed in the meantime/)
    }
  })

  test('is refused into one that is gone, and into itself', () => {
    const without = structuredClone(document)
    delete without.exercises[idOf(operation.into.exercise.name)]
    expect(() => save(without, [operation])).toThrowError(EditError)
    expect(() => save(document, [{ ...operation, into: { exercise: operation.base } }])).toThrowError(EditError)
  })
})

test('the inbox hears nothing of the ids', () => {
  const id = workoutId('Push A')
  const { body } = inboxFile([{ op: 'putWorkout', workout: shown(id) as SyncWorkout, base: shown(id) as SyncWorkout }], at)
  const { operations: [operation] } = JSON.parse(body) as { operations: { workout: SyncWorkout; base: SyncWorkout }[] }
  for (const workout of [operation!.workout, operation!.base]) {
    expect(workout.id).toBe(id.toUpperCase())
    expect(workout.exercises.length).toBeGreaterThan(0)
    expect(workout.exercises.flatMap((e) => [e, ...e.sets]).filter((part) => 'id' in part || 'own' in part)).toEqual([])
  }
})
