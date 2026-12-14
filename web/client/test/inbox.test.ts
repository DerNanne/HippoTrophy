import { describe, expect, test } from 'vitest'
import { plan, readInboxFile, rebased, touched, type File, type InboxState } from '../src/lib/inbox'
import { filesInMultistatus } from '../src/lib/dav'
import { syncFormat, type SyncExercise, type SyncOperation, type SyncTemplate, type SyncWorkout } from '../src/lib/sync'

/**
 * The app's `InboxPlannerTests`, case for case: the web app has to foresee what
 * the iPhone will make of a file, or it shows a change as waiting that the
 * iPhone will refuse.
 */
let next = 0
function template(name: string, extra: Partial<SyncTemplate> = {}): SyncTemplate {
  next += 1
  return {
    id: `00000000-0000-4000-8000-${String(next).padStart(12, '0')}`,
    name, notes: '',
    exercises: [{
      exercise: 'Back Squat', catalogKey: 'back-squat', notes: '', instructions: '', mode: 'bilateral',
      assistance: 'unassisted', effortScale: 'off',
      sets: [{ side: 'both', done: false, values: [
        { key: 'weight', label: 'Weight', type: 'weight', number: 100 },
        { key: 'reps', label: 'Reps', type: 'reps', number: 5 },
      ] }],
    }],
    ...extra,
  }
}

function state(...templates: SyncTemplate[]): InboxState {
  return { templates: new Map(templates.map((t) => [t.id, t])), order: templates.map((t) => t.id), workouts: new Map(), exercises: new Map(), gyms: new Map(), machines: new Map(), catalog: new Map() }
}

function file(name: string, ...operations: SyncOperation[]): File {
  return { name, content: { ok: true, file: { syncFormat, createdAt: '2026-11-15T10:00:00Z', operations } } }
}

const legs: SyncTemplate = { id: 'AAAAAAAA-0000-4000-8000-000000000001', name: 'Legs', notes: '', exercises: [] }

describe('foresees the app', () => {
  test('a new template stands first', () => {
    const push = template('Push')
    const result = plan([file('1.json', { op: 'putTemplate', template: push })], state(legs))
    expect(result.outcomes.map((o) => o.outcome)).toEqual([{ kind: 'apply', changes: [{ kind: 'added', name: 'Push' }] }])
    expect(result.result.order).toEqual([push.id, legs.id])
  })

  test('a change applies while the template is as the web app saw it', () => {
    const push = template('Push')
    const result = plan([file('1.json', { op: 'putTemplate', template: { ...push, notes: 'Slow negatives' }, base: push })], state(legs, push))
    expect(result.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'changed', name: 'Push' }] })
    expect(result.result.templates.get(push.id)?.notes).toBe('Slow negatives')
    expect(result.result.order).toEqual([legs.id, push.id])
  })

  test('a change waits when the template changed on the iPhone', () => {
    const push = template('Push')
    const here = state({ ...push, name: 'Push A' })
    const result = plan([file('1.json', { op: 'putTemplate', template: { ...push, notes: 'Slow negatives' }, base: push })], here)
    expect(result.outcomes[0]!.outcome).toEqual({ kind: 'conflict', conflict: { kind: 'changedHere', name: 'Push A' } })
    expect(result.result).toEqual(here)
  })

  test('a change waits when the template was deleted on the iPhone', () => {
    const push = template('Push')
    const result = plan([file('1.json', { op: 'putTemplate', template: { ...push, notes: 'x' }, base: push })], state(legs))
    expect(result.outcomes[0]!.outcome).toEqual({ kind: 'conflict', conflict: { kind: 'deletedHere', name: 'Push' } })
  })

  test('deleting and restoring say themselves', () => {
    const push = template('Push')
    const deleted = { ...push, deletedAt: '2026-11-15T10:00:00Z' }
    const first = plan([file('1.json', { op: 'putTemplate', template: deleted, base: push })], state(push))
    expect(first.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'trashed', name: 'Push' }] })
    const back = plan([file('2.json', { op: 'putTemplate', template: push, base: deleted })], first.result)
    expect(back.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'restored', name: 'Push' }] })
  })

  test('restoring a planned workout on a new day says restored', () => {
    const deleted = template('Legs', { deletedAt: '2026-11-15T10:00:00Z', plannedFor: '2026-11-01T00:00:00Z' })
    const { deletedAt: _, ...back } = { ...deleted, plannedFor: '2026-11-16T00:00:00Z' }
    const result = plan([file('1.json', { op: 'putTemplate', template: back, base: deleted })], state(deleted))
    expect(result.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'restored', name: 'Legs' }] })
  })

  test('deletes only what the web app saw, and what is gone already changes nothing', () => {
    const push = template('Push')
    const deleted = plan([file('1.json', { op: 'deleteTemplate', id: push.id, base: push })], state(legs, push))
    expect(deleted.result.order).toEqual([legs.id])
    const refused = plan([file('1.json', { op: 'deleteTemplate', id: push.id, base: push })], state({ ...push, notes: 'phone' }))
    expect(refused.outcomes[0]!.outcome).toEqual({ kind: 'conflict', conflict: { kind: 'changedHere', name: 'Push' } })
    const gone = plan([file('1.json', { op: 'deleteTemplate', id: push.id, base: push })], state(legs))
    expect(gone.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [] })
  })

  test('the order from the web app leaves templates made on the iPhone in front', () => {
    const a = template('A'), b = template('B'), made = template('New here')
    const result = plan([file('1.json', { op: 'orderTemplates', ids: [b.id, a.id, '00000000-0000-4000-8000-ffffffffffff'] })], state(made, a, b))
    expect(result.result.order).toEqual([made.id, b.id, a.id])
  })

  test('a file taken twice changes nothing the second time', () => {
    const push = template('Push')
    for (const operation of [
      { op: 'putTemplate', template: push },
      { op: 'putTemplate', template: { ...push, notes: 'n' }, base: push },
      { op: 'deleteTemplate', id: push.id, base: push },
    ] as SyncOperation[]) {
      const once = plan([file('1.json', operation)], state(push))
      const twice = plan([file('1.json', operation)], once.result)
      expect(twice.result).toEqual(once.result)
      expect(twice.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [] })
    }
  })

  // The web app writes one operation per template in a file, so it never makes
  // such a file; the app's planner reads it so too.
  test('two steps on one template in one file, taken twice, end as a conflict', () => {
    const push = template('Push')
    const files = [file('1.json', { op: 'putTemplate', template: push }, { op: 'putTemplate', template: { ...push, notes: 'n' }, base: push })]
    const once = plan(files, state())
    const twice = plan(files, once.result)
    expect(twice.result).toEqual(once.result)
    expect(twice.outcomes[0]!.outcome).toEqual({ kind: 'conflict', conflict: { kind: 'alreadyHere', name: 'Push' } })
  })

  test('a file applies whole or not at all', () => {
    const push = template('Push'), other = template('Other')
    const result = plan([file('1.json', { op: 'putTemplate', template: push }, { op: 'deleteTemplate', id: other.id, base: { ...other, notes: 'stale' } })], state(other))
    expect(result.outcomes[0]!.outcome.kind).toBe('conflict')
    expect(result.result.templates.has(push.id)).toBe(false)
  })

  test('a later file builds on an earlier one, in the order of their names', () => {
    const push = template('Push')
    const result = plan([file('2.json', { op: 'putTemplate', template: { ...push, notes: 'second' }, base: push }), file('1.json', { op: 'putTemplate', template: push })], state())
    expect(result.outcomes.map((o) => o.name)).toEqual(['1.json', '2.json'])
    expect(result.outcomes.every((o) => o.outcome.kind === 'apply')).toBe(true)
  })

  test('ids match whatever their case, as UUIDs do', () => {
    const push = template('Push', { id: 'ABCDEF01-0000-4000-8000-000000000001' })
    const lower = { ...push, id: push.id.toLowerCase(), notes: 'n' }
    const result = plan([file('1.json', { op: 'putTemplate', template: lower, base: push })], state(push))
    expect(result.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'changed', name: 'Push' }] })
  })

  test('an absent value and a missing key are the same', () => {
    const push = template('Push', { gym: undefined })
    const withKeyOrder = JSON.parse(JSON.stringify({ exercises: push.exercises, name: push.name, id: push.id, notes: '' }))
    const result = plan([file('1.json', { op: 'deleteTemplate', id: push.id, base: withKeyOrder })], state(push))
    expect(result.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'deleted', name: 'Push' }] })
  })
})

describe('reads a file as the app does', () => {
  test('one version, nothing half-read', () => {
    expect(readInboxFile('{"syncFormat": 3, "createdAt": "x", "operations": []}')).toEqual({ ok: false, tooNew: 3 })
    expect(readInboxFile('{"syncFormat": 2, "createdAt": "x", "operations": [{"op": "putPhoto"}]}')).toEqual({ ok: false })
    expect(readInboxFile('<html>')).toEqual({ ok: false })
    expect(readInboxFile('{"syncFormat": 2, "createdAt": "x", "operations": []}').ok).toBe(true)
  })

  test('brings a file of version 1 forward', () => {
    const kept = { id: 'A', name: 'Push', notes: '', exercises: [] }
    const variant = { ...kept, id: 'B', plannedFor: '2026-11-01T00:00:00Z' }
    const content = readInboxFile(JSON.stringify({ syncFormat: 1, createdAt: '2026-11-15T10:00:00Z', operations: [
      { op: 'putTemplate', template: { ...kept, archived: true }, base: { ...kept, archived: false } },
      { op: 'putTemplate', template: { ...variant, archived: true }, base: { ...variant, archived: false } },
      { op: 'deleteTemplate', id: 'A', base: { ...kept, archived: true } },
      { op: 'orderTemplates', ids: ['A'] },
    ] }))
    expect(content).toEqual({ ok: true, file: { syncFormat, createdAt: '2026-11-15T10:00:00Z', operations: [
      { op: 'putTemplate', template: kept, base: kept },
      { op: 'putTemplate', template: { ...variant, deletedAt: '2026-11-15T10:00:00Z' }, base: variant },
      { op: 'deleteTemplate', id: 'A', base: kept },
      { op: 'orderTemplates', ids: ['A'] },
    ] } })
  })

  test('what cannot be read stays and is said', () => {
    const result = plan([{ name: '1.json', content: { ok: false, tooNew: 2 } }, { name: '2.json', content: { ok: false } }], state(legs))
    expect(result.outcomes.map((o) => o.outcome)).toEqual([{ kind: 'tooNew', version: 2 }, { kind: 'unreadable' }])
  })
})

describe('apply mine anyway', () => {
  test('writes over what the iPhone changed', () => {
    const push = template('Push')
    const mine: SyncOperation[] = [{ op: 'putTemplate', template: { ...push, notes: 'mine' }, base: push }]
    const now = state({ ...push, name: 'Push A' })
    const again = rebased(mine, now)
    const result = plan([file('1.json', ...again)], now)
    expect(result.outcomes[0]!.outcome.kind).toBe('apply')
    expect(result.result.templates.get(push.id)?.notes).toBe('mine')
    expect(result.result.templates.get(push.id)?.name).toBe('Push')
  })

  test('brings back what the iPhone deleted, and drops a delete of what is gone', () => {
    const push = template('Push')
    const again = rebased([
      { op: 'putTemplate', template: { ...push, notes: 'mine' }, base: push },
      { op: 'deleteTemplate', id: legs.id, base: legs },
    ], state())
    expect(again).toEqual([{ op: 'putTemplate', template: { ...push, notes: 'mine' } }])
    expect(plan([file('1.json', ...again)], state()).outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'added', name: 'Push' }] })
  })
})

test('says which templates a plan touches', () => {
  const push = template('Push')
  const after = plan([file('1.json', { op: 'putTemplate', template: { ...push, notes: 'n' }, base: push })], state(legs, push)).result
  expect(touched(state(legs, push), after)).toEqual({ ids: new Set([push.id]), workouts: new Set(), exercises: new Set(), gyms: new Set(), machines: new Set(), reordered: false })
  const moved = plan([file('1.json', { op: 'orderTemplates', ids: [push.id, legs.id] })], state(legs, push)).result
  expect(touched(state(legs, push), moved).reordered).toBe(true)
})

test('reads the files of a folder from what Apache answers', () => {
  const xml = `<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
<D:response xmlns:lp1="DAV:"><D:href>/dav/alex/HippoTrophy/inbox/</D:href><D:propstat><D:prop><lp1:resourcetype><D:collection/></lp1:resourcetype></D:prop></D:propstat></D:response>
<D:response xmlns:lp1="DAV:"><D:href>/dav/alex/HippoTrophy/inbox/conflicts/</D:href><D:propstat><D:prop><lp1:resourcetype><D:collection/></lp1:resourcetype></D:prop></D:propstat></D:response>
<D:response xmlns:lp1="DAV:"><D:href>/dav/alex/HippoTrophy/inbox/2026-11-15T10-00-00Z-ab12cd34.json</D:href><D:propstat><D:prop><lp1:resourcetype/></D:prop></D:propstat></D:response>
<D:response xmlns:lp1="DAV:"><D:href>/dav/alex/HippoTrophy/inbox/a%20b.json</D:href><D:propstat><D:prop><lp1:resourcetype/></D:prop></D:propstat></D:response>
</D:multistatus>`
  expect(filesInMultistatus(xml)).toEqual(['2026-11-15T10-00-00Z-ab12cd34.json', 'a b.json'])
})

describe('workouts, as the app plans them', () => {
  const day = '2026-11-13T18:00:00Z'
  const workout = (name: string, extra: Partial<SyncWorkout> = {}): SyncWorkout => {
    next += 1
    return { id: `10000000-0000-4000-8000-${String(next).padStart(12, '0')}`, name, date: day, notes: '', durationSeconds: 3600, exercises: [], ...extra }
  }
  const with_ = (...workouts: SyncWorkout[]): InboxState => ({ ...state(), workouts: new Map(workouts.map((w) => [w.id, w])) })

  test('one logged in the web app is added, the templates left as they are', () => {
    const push = workout('Push')
    const result = plan([file('1.json', { op: 'putWorkout', workout: push })], with_())
    expect(result.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'workoutAdded', name: 'Push', date: day }] })
    expect(result.result.workouts.get(push.id)).toEqual(push)
    expect(result.result.order).toEqual([])
  })

  test('a change applies while the workout is as the web app saw it, and waits when it is not', () => {
    const push = workout('Push')
    const mine = { ...push, notes: 'Web' }
    expect(plan([file('1.json', { op: 'putWorkout', workout: mine, base: push })], with_(push)).outcomes[0]!.outcome)
      .toEqual({ kind: 'apply', changes: [{ kind: 'workoutChanged', name: 'Push', date: day }] })
    expect(plan([file('1.json', { op: 'putWorkout', workout: mine, base: push })], with_({ ...push, notes: 'Phone' })).outcomes[0]!.outcome)
      .toEqual({ kind: 'conflict', conflict: { kind: 'workoutChangedHere', name: 'Push', date: day } })
    expect(plan([file('1.json', { op: 'putWorkout', workout: mine, base: push })], with_()).outcomes[0]!.outcome)
      .toEqual({ kind: 'conflict', conflict: { kind: 'workoutDeletedHere', name: 'Push', date: day } })
  })

  test('deletes only what the web app saw', () => {
    const push = workout('Push')
    const result = plan([file('1.json', { op: 'deleteWorkout', id: push.id, base: push })], with_(push))
    expect(result.result.workouts.size).toBe(0)
    expect(plan([file('1.json', { op: 'deleteWorkout', id: push.id, base: push })], with_({ ...push, name: 'A' })).outcomes[0]!.outcome.kind).toBe('conflict')
  })

  test('apply mine anyway works for workouts too', () => {
    const push = workout('Push')
    const again = rebased([{ op: 'putWorkout', workout: { ...push, notes: 'mine' }, base: push }], with_({ ...push, notes: 'phone' }))
    const result = plan([file('1.json', ...again)], with_({ ...push, notes: 'phone' }))
    expect(result.result.workouts.get(push.id)?.notes).toBe('mine')
  })

  test('says which workouts a plan touches', () => {
    const push = workout('Push')
    const after = plan([file('1.json', { op: 'deleteWorkout', id: push.id, base: push })], with_(push)).result
    expect(touched(with_(push), after).workouts).toEqual(new Set([push.id]))
  })
})

describe('own exercises, as the app plans them', () => {
  const exercise = (name: string, extra: Partial<SyncExercise> = {}): SyncExercise => ({
    name, category: 'Strength', muscleGroupNames: ['chest'], secondaryMuscleGroupNames: [], tracksSets: true, sides: 'both',
    offersAssistance: false, fields: [{ key: 'weight', label: 'Weight', type: 'weight' }, { key: 'reps', label: 'Reps', type: 'reps' }],
    ...extra,
  })
  const withExercises = (exercises: SyncExercise[], workouts: SyncWorkout[] = []): InboxState => ({
    ...state(),
    exercises: new Map(exercises.map((e) => [e.name.trim().toLocaleLowerCase(), e])),
    workouts: new Map(workouts.map((w) => [w.id, w])),
  })
  const loggedWith = (name: string): SyncWorkout => ({
    id: 'B0000000-0000-4000-8000-000000000001', name: 'Push', date: '2026-11-13T18:00:00Z', notes: '',
    exercises: [{ exercise: name, notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off', sets: [] }],
  })

  test('a new one is added unless the name is taken', () => {
    const press = exercise('Floor Press')
    const added = plan([file('1.json', { op: 'putExercise', exercise: press })], withExercises([]))
    expect(added.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'exerciseAdded', name: 'Floor Press' }] })
    expect(plan([file('2.json', { op: 'putExercise', exercise: exercise('floor press', { category: 'Cardio' }) })], added.result).outcomes[0]!.outcome)
      .toEqual({ kind: 'conflict', conflict: { kind: 'exerciseNameTaken', name: 'floor press' } })
  })

  test('a rename reaches its entries, and taken twice changes nothing', () => {
    const press = exercise('Floor Press')
    const renamed = { ...press, name: 'Floor Press (Dumbbell)' }
    const result = plan([file('1.json', { op: 'putExercise', exercise: renamed, base: press })], withExercises([press], [loggedWith('floor press')]))
    expect(result.result.workouts.values().next().value!.exercises[0]!.exercise).toBe('Floor Press (Dumbbell)')
    expect([...result.result.exercises.keys()]).toEqual(['floor press (dumbbell)'])
    expect(plan([file('1.json', { op: 'putExercise', exercise: renamed, base: press })], result.result).outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [] })
  })

  test('how it logs changes only while nothing is logged; the rest is free', () => {
    const press = exercise('Floor Press')
    const once = { ...press, tracksSets: false }
    expect(plan([file('1.json', { op: 'putExercise', exercise: once, base: press })], withExercises([press])).outcomes[0]!.outcome.kind).toBe('apply')
    const used = withExercises([press], [loggedWith('Floor Press')])
    expect(plan([file('1.json', { op: 'putExercise', exercise: once, base: press })], used).outcomes[0]!.outcome)
      .toEqual({ kind: 'conflict', conflict: { kind: 'exerciseInUse', name: 'Floor Press' } })
    expect(plan([file('1.json', { op: 'putExercise', exercise: { ...press, restSeconds: 90, category: 'Isometrics' }, base: press })], used).outcomes[0]!.outcome.kind).toBe('apply')
  })

  test('deletes only what the web app saw', () => {
    const press = exercise('Floor Press')
    expect(plan([file('1.json', { op: 'deleteExercise', base: press })], withExercises([{ ...press, restSeconds: 30 }])).outcomes[0]!.outcome.kind).toBe('conflict')
    const deleted = plan([file('1.json', { op: 'deleteExercise', base: press })], withExercises([press]))
    expect(deleted.result.exercises.size).toBe(0)
  })
})

describe('gyms and machines, as the app plans them', () => {
  const rack = { name: 'Rack' }
  const withGyms = (gyms: { name: string; machines: string[] }[], machines: { name: string }[], workouts: SyncWorkout[] = []): InboxState => ({
    ...state(),
    gyms: new Map(gyms.map((g) => [g.name.toLocaleLowerCase(), g])),
    machines: new Map(machines.map((m) => [m.name.toLocaleLowerCase(), m])),
    workouts: new Map(workouts.map((w) => [w.id, w])),
  })
  const trainedAt = (gym: string, machine: string): SyncWorkout => ({
    id: 'C0000000-0000-4000-8000-000000000001', name: 'Push', date: '2026-11-13T18:00:00Z', notes: '', gym,
    exercises: [{ exercise: 'Bench', notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off', machine, sets: [] }],
  })

  test('a gym needs machines that are there', () => {
    expect(plan([file('1.json', { op: 'putGym', gym: { name: 'Home', machines: ['Rower'] } })], withGyms([], [rack])).outcomes[0]!.outcome)
      .toEqual({ kind: 'conflict', conflict: { kind: 'machineDeletedHere', name: 'Rower' } })
    expect(plan([file('1.json', { op: 'putGym', gym: { name: 'Home', machines: ['Rack'] } })], withGyms([], [rack])).outcomes[0]!.outcome.kind).toBe('apply')
  })

  test('machines in another order are the same gym', () => {
    const home = { name: 'Home', machines: ['Rack', 'Rower'] }
    const result = plan([file('1.json', { op: 'putGym', gym: { name: 'Home', machines: ['Rower'] }, base: { name: 'Home', machines: ['rower', 'Rack'] } })],
      withGyms([home], [rack, { name: 'Rower' }]))
    expect(result.outcomes[0]!.outcome.kind).toBe('apply')
  })

  test('renaming or deleting a gym reaches what was trained there', () => {
    const home = { name: 'Home', machines: [] }
    const renamed = plan([file('1.json', { op: 'putGym', gym: { name: 'Garage', machines: [] }, base: home })], withGyms([home], [], [trainedAt('home', 'Rack')]))
    expect(renamed.result.workouts.values().next().value!.gym).toBe('Garage')
    const deleted = plan([file('2.json', { op: 'deleteGym', base: { name: 'Garage', machines: [] } })], renamed.result)
    expect('gym' in deleted.result.workouts.values().next().value!).toBe(false)
  })

  test('renaming or deleting a machine reaches its entries and gyms', () => {
    const home = { name: 'Home', machines: ['Rack'] }
    const renamed = plan([file('1.json', { op: 'putMachine', machine: { name: 'Squat Rack' }, base: rack })], withGyms([home], [rack], [trainedAt('Home', 'rack')]))
    expect(renamed.result.workouts.values().next().value!.exercises[0]!.machine).toBe('Squat Rack')
    expect(renamed.result.gyms.get('home')!.machines).toEqual(['Squat Rack'])
    const deleted = plan([file('2.json', { op: 'deleteMachine', base: { name: 'Squat Rack' } })], renamed.result)
    expect('machine' in deleted.result.workouts.values().next().value!.exercises[0]!).toBe(false)
    expect(deleted.result.gyms.get('home')!.machines).toEqual([])
  })
})
