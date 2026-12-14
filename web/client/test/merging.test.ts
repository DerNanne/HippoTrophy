import { expect, test } from 'vitest'
import { merge, suggested } from '../src/lib/merging'
import { plan, rebased, type InboxState } from '../src/lib/inbox'
import type { SyncExercise, SyncOperation } from '../src/lib/sync'

const exercise = (name: string, fields: [string, string, string][], sides = 'both', tracksSets = true): SyncExercise => ({
  name, category: 'Strength', muscleGroupNames: ['back'], secondaryMuscleGroupNames: [], tracksSets, sides, offersAssistance: false,
  fields: fields.map(([key, label, type]) => ({ key, label, type })),
})
const rowing = exercise('Rowing', [['weight', 'Weight', 'weight'], ['f1', 'Strokes', 'reps']])
const row = exercise('Row', [['reps', 'Reps', 'reps'], ['weight', 'Weight', 'weight'], ['f1', 'Grip', 'text']])
const pullUp = exercise('Pull-Up', [['reps', 'Reps', 'reps']])

test('says why two cannot be one, as the iPhone does', () => {
  const problem = (r: ReturnType<typeof merge>) => ('problem' in r ? r.problem : undefined)
  expect(problem(merge(rowing, exercise('Run', [], 'both', false), new Map(), false))).toMatch(/tracks sets/)
  expect(problem(merge(rowing, exercise('Row', [['weight', 'Weight', 'weight']], 'one'), new Map(), false))).toMatch(/bilateral/)
  expect(problem(merge(rowing, pullUp, new Map([['weight', undefined], ['f1', 'reps']]), true))).toMatch(/no field for “Weight”/)
  expect(problem(merge(rowing, row, new Map([['weight', 'weight'], ['f1', 'weight']]), false))).toMatch(/different kinds/)
  expect(problem(merge(rowing, row, new Map([['weight', 'weight']]), false))).toMatch(/nowhere to go/)
})

test('suggests the field of the same title and type, the rest as new', () => {
  expect([...suggested(rowing, row)]).toEqual([['weight', 'weight'], ['f1', undefined]])
})

test('a merge whose target changed on the iPhone waits; again, it goes over what is there now', () => {
  const state: InboxState = {
    templates: new Map(), order: [], workouts: new Map(), gyms: new Map(), machines: new Map(), catalog: new Map(),
    exercises: new Map([['rowing', rowing], ['row', { ...row, restSeconds: 90 }]]),
  }
  const op: SyncOperation = { op: 'mergeExercise', base: rowing, into: { exercise: row }, fields: [{ from: 'weight', to: 'weight' }, { from: 'f1' }] }
  const file = (operations: SyncOperation[]) => ({ name: '1.json', content: { ok: true as const, file: { syncFormat: 2, createdAt: '', operations } } })
  expect(plan([file([op])], state).outcomes[0]!.outcome).toEqual({ kind: 'conflict', conflict: { kind: 'exerciseChangedHere', name: 'Row' } })
  const again = plan([file(rebased([op], state))], state)
  expect(again.outcomes[0]!.outcome).toEqual({ kind: 'apply', changes: [{ kind: 'exerciseMerged', name: 'Rowing', into: 'Row' }] })
  expect(again.result.exercises.get('row')?.fields.map((f) => f.label)).toEqual(['Reps', 'Weight', 'Grip', 'Strokes'])
  expect(again.result.exercises.has('rowing')).toBe(false)
})
