import { expect, test } from 'vitest'
import { merge, moves, suggested } from '../src/lib/merging'
import type { SyncExercise } from '../src/lib/sync'
import { merges } from './documents'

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

test('suggests for every merge what the app does', () => {
  const all = merges()
  expect(all.length).toBeGreaterThan(2)
  for (const { operation, fields } of all) expect(moves(suggested(operation.base, operation.into.exercise), operation.base)).toEqual(fields)
})
