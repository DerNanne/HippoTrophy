import { expect, test } from 'vitest'
import { addField, addableTypes, newExercise, problem, removeField, setRest, toggleMuscle } from '../src/lib/exercises'
import type { Contents } from '../src/lib/contents'

const contents = (names: string[]): Contents => ({
  templates: new Map(), order: [], workouts: new Map(), gyms: new Map(), machines: new Map(), catalog: new Map(),
  exercises: new Map(names.map((n) => [n.toLocaleLowerCase(), { ...newExercise(n) }])),
})

const drawn = /^f_[0-9a-f]{8}$/

test('a field of one\'s own gets a key no other device would give', () => {
  let e = newExercise('Sled')
  e = addField(e, 'number')
  e = addField(e, 'time')
  const keys = e.fields.map((f) => f.key)
  expect(keys.slice(0, 2)).toEqual(['weight', 'reps'])
  expect(keys[2]).toMatch(drawn)
  expect(keys[3]).toMatch(drawn)
  expect(keys[3]).not.toBe(keys[2])
  expect(addField(e, 'weight')).toBe(e)
  expect(addableTypes(e.fields)).toEqual(['number', 'time', 'heartRate', 'text'])
})

test('a key a field here has is drawn again, and a numbered one from before stays', () => {
  const sled = { ...newExercise('Sled'), fields: [...newExercise().fields, { key: 'f1', label: 'Load', type: 'number' }] }
  const keys = ['f1', 'f_0000002a'][Symbol.iterator]()
  const added = addField(sled, 'time', () => keys.next().value ?? 'none left')
  expect(added.fields.map((f) => f.key)).toEqual(['weight', 'reps', 'f1', 'f_0000002a'])
})

test('the key of a field taken out is not given to the next one', () => {
  let e = addField(newExercise('Sled'), 'number')
  const gone = e.fields[2]!.key
  e = addField(removeField(e, 2), 'text')
  expect(e.fields.at(-1)!.key).not.toBe(gone)
})

test('six fields at most, and help only with a weight', () => {
  let e = newExercise('X')
  for (const t of ['number', 'number', 'number', 'number', 'number']) e = addField(e, t)
  expect(e.fields).toHaveLength(6)
  const helped = { ...newExercise('Dip'), offersAssistance: true }
  expect(removeField(helped, 0).offersAssistance).toBe(false)
})

test('a muscle is main or along the way, not both', () => {
  let e = toggleMuscle(newExercise('X'), 'chest', 'main')
  e = toggleMuscle(e, 'triceps', 'secondary')
  e = toggleMuscle(e, 'triceps', 'main')
  expect(e.muscleGroupNames).toEqual(['chest', 'triceps'])
  expect(e.secondaryMuscleGroupNames).toEqual([])
})

test('a rest is seconds, or a time with a colon', () => {
  expect(setRest(newExercise('X'), '90').restSeconds).toBe(90)
  expect(setRest(newExercise('X'), '1:30').restSeconds).toBe(90)
  expect(setRest(newExercise('X'), '0').restSeconds).toBe(0)
  expect('restSeconds' in setRest({ ...newExercise('X'), restSeconds: 90 }, '')).toBe(false)
})

test('one that cannot be read stays as typed, and nothing is saved until it can', () => {
  const typed = setRest({ ...newExercise('X'), restSeconds: 60 }, '2 min')
  expect(typed.restTyped).toBe('2 min')
  expect(problem(typed, contents([]), undefined)).toBe('⚠️ Rest: “2 min” cannot be read. Type seconds or m:ss.')
  expect(problem(toggleMuscle(typed, 'quads', 'main'), contents([]), undefined)).toMatch(/2 min/)
  expect(setRest(typed, '2:00')).toEqual({ ...newExercise('X'), restSeconds: 120 })
  expect(problem(setRest(typed, ''), contents([]), undefined)).toBeUndefined()
})

test('a name free among the own ones, its own allowed', () => {
  expect(problem(newExercise(' '), contents([]), undefined)).toMatch(/name/)
  expect(problem(newExercise('dip'), contents(['Dip']), undefined)).toMatch(/already/)
  expect(problem(newExercise('DIP'), contents(['Dip']), newExercise('Dip'))).toBeUndefined()
  expect(problem({ ...newExercise('Y'), fields: [] }, contents([]), undefined)).toMatch(/field/)
})
