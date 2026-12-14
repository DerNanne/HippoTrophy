import { expect, test } from 'vitest'
import { addField, addableTypes, newExercise, problem, removeField, toggleMuscle } from '../src/lib/exercises'
import type { InboxState } from '../src/lib/inbox'

const state = (names: string[]): InboxState => ({
  templates: new Map(), order: [], workouts: new Map(), gyms: new Map(), machines: new Map(), catalog: new Map(),
  exercises: new Map(names.map((n) => [n.toLocaleLowerCase(), { ...newExercise(n) }])),
})

test('fields get the keys the app gives them', () => {
  let e = newExercise('Sled')
  e = addField(e, 'number')
  e = addField(e, 'time')
  expect(e.fields.map((f) => f.key)).toEqual(['weight', 'reps', 'f1', 'f2'])
  expect(addField(e, 'weight')).toBe(e)
  expect(addableTypes(e.fields)).toEqual(['number', 'time', 'heartRate', 'text'])
  e = removeField(e, 2)
  expect(addField(e, 'text').fields.at(-1)!.key).toBe('f1')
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

test('a name free among the own ones, its own allowed', () => {
  expect(problem(newExercise(' '), state([]), undefined)).toMatch(/name/)
  expect(problem(newExercise('dip'), state(['Dip']), undefined)).toMatch(/already/)
  expect(problem(newExercise('DIP'), state(['Dip']), newExercise('Dip'))).toBeUndefined()
  expect(problem({ ...newExercise('Y'), fields: [] }, state([]), undefined)).toMatch(/field/)
})
