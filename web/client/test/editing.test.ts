import { readFileSync } from 'node:fs'
import { describe, expect, test } from 'vitest'
import { parseBackup } from '../src/lib/backup'
import { same } from '../src/lib/contents'
import { syncTemplate, syncWorkout, type SyncEntry, type SyncTemplate, type SyncWorkout } from '../src/lib/sync'
import {
  addSet, blocks, choosableExercises, exerciseOf, inputText, moveEntry, newEntry, parseDuration, parseValue, removeEntry, removeSet,
  setDone, setDuration, setValue, unreadable,
} from '../src/lib/editing'

const file = parseBackup(readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8'))
const templates = (file.templates ?? []).map(syncTemplate)
const push = templates.find((t) => t.name === 'Push Day' && !t.plannedFor)!
const legs = templates.find((t) => t.name === 'Legs' && !t.plannedFor)!
const exercise = (name: string) => choosableExercises(file).find((e) => e.name === name)!

describe('supersets stay together', () => {
  test('a superset is one block', () => {
    // Bench, [Pull-Up + Cable Fly], [Row + Push-Up], Carry, Erg
    expect(blocks(push).map((b) => b.count)).toEqual([1, 2, 2, 1, 1])
  })

  test('and moves whole', () => {
    const moved = moveEntry(push, 2, -1)
    expect(moved.exercises.map((e) => e.exercise).slice(0, 3)).toEqual(['Pull-Up', 'Cable Fly', 'Barbell Bench Press'])
    expect(moveEntry(push, 0, -1)).toBe(push)
    expect(push.exercises[0]!.exercise).toBe('Barbell Bench Press')
  })

  test('the partner left behind is an exercise of its own again', () => {
    const removed = removeEntry(push, 1)
    const fly = removed.exercises.find((e) => e.exercise === 'Cable Fly')!
    expect(fly.supersetGroup).toBeUndefined()
    expect(fly.sets.every((s) => s.supersetPosition === undefined)).toBe(true)
    const row = removed.exercises.find((e) => e.exercise === 'Push-Up')!
    expect(row.supersetGroup).toBe(2)
  })

  test('their sets are the iPhone\'s to arrange', () => {
    const pullUp = push.exercises[1]!
    expect(addSet(pullUp, exercise('Pull-Up'))).toBe(pullUp)
    expect(removeSet(pullUp, 0)).toBe(pullUp)
  })
})

describe('sets', () => {
  test('a new set copies the last, planned', () => {
    const bench = push.exercises[0]!
    const more = addSet(bench, exercise('Barbell Bench Press'))
    expect(more.sets.length).toBe(bench.sets.length + 1)
    expect(more.sets.at(-1)).toEqual({ ...bench.sets.at(-1)!, id: more.sets.at(-1)!.id, done: false })
    expect(bench.sets.length).toBe(4)
  })

  test('left and right apart get one more on each side', () => {
    const split = legs.exercises.find((e) => e.mode === 'perSide')!
    const more = addSet(split, exercise('Bulgarian Split Squat'))
    expect(more.sets.slice(-2).map((s) => s.side)).toEqual(['left', 'right'])
  })

  test('an empty entry starts from the exercise\'s fields', () => {
    const empty: SyncEntry = { ...push.exercises[0]!, sets: [] }
    expect(addSet(empty, exercise('Barbell Bench Press')).sets).toEqual([{ id: expect.any(String), side: 'both', done: false, values: [
      { key: exercise('Barbell Bench Press').fields[0]!.key, label: 'Weight', type: 'weight' },
      { key: exercise('Barbell Bench Press').fields[1]!.key, label: 'Reps', type: 'reps' },
    ] }])
  })

  test('a value typed in, and nothing for empty', () => {
    expect(parseValue('weight', '100', 'kg')).toEqual({ number: 100 })
    expect(parseValue('weight', '225', 'lb')).toEqual({ number: 102.058 })
    expect(parseValue('reps', '8', 'kg')).toEqual({ number: 8 })
    expect(parseValue('time', '1:30', 'kg')).toEqual({ number: 90 })
    expect(parseValue('time', '45', 'kg')).toEqual({ number: 45 })
    expect(parseValue('number', '2,5', 'kg')).toEqual({ number: 2.5 })
    expect(parseValue('weight', '', 'kg')).toEqual({})
    expect(parseValue('weight', 'heavy', 'kg')).toBeUndefined()
    expect(parseValue('text', 'Slow', 'kg')).toEqual({ text: 'Slow' })
  })

  test('and shown again as typed', () => {
    expect(inputText({ key: 'w', label: 'Weight', type: 'weight', number: 102.058 }, 'lb')).toBe('225')
    expect(inputText({ key: 't', label: 'Time', type: 'time', number: 90 }, 'kg')).toBe('1:30')
  })

  test('setting a value leaves nothing of the old one', () => {
    const bench = push.exercises[0]!
    const changed = setValue(bench, 0, 0, {})
    expect(changed.sets[0]!.values[0]).toEqual({ key: bench.sets[0]!.values[0]!.key, label: bench.sets[0]!.values[0]!.label, type: 'weight' })
  })
})

describe('a new entry', () => {
  test('in the mode the exercise was last logged in', () => {
    const entry = newEntry(exercise('Bulgarian Split Squat'), file)
    expect(entry.mode).toBe('perSide')
    expect(entry.sets.map((s) => s.side)).toEqual(['left', 'right'])
    expect(entry.catalogKey).toBe(exercise('Bulgarian Split Squat').catalogKey)
  })

  test('an own exercise has no catalog key, and the entry finds its exercise', () => {
    const own = choosableExercises(file).find((e) => e.catalogKey == null)!
    const entry = newEntry(own, file)
    expect('catalogKey' in entry).toBe(false)
    expect(exerciseOf(entry, file)).toBe(own)
  })

  test('with its help, logged in the weight\'s place', () => {
    const pullUp = exercise('Pull-Up')
    const entry = newEntry(pullUp, file)
    if (entry.assistance !== 'unassisted') {
      expect(entry.sets[0]!.values.some((v) => v.type === 'assistance')).toBe(true)
    } else {
      expect(entry.sets[0]!.values.some((v) => v.type === 'assistance')).toBe(false)
    }
  })
})

describe('what cannot be read', () => {
  const bench = push.exercises[0]!
  const typo = setValue(bench, 0, 0, { typed: '1O2,5' })
  const withEntry = (entry: SyncEntry): SyncTemplate => ({ ...push, exercises: [entry, ...push.exercises.slice(1)] })
  const workout = (file.workouts ?? []).map(syncWorkout).find((w) => w.durationSeconds != null)!

  test('is shown as it was typed, in either unit, and outlasts every other change', () => {
    const changed = setDone(setValue(typo, 0, 1, { number: 8 }), 0, true)
    expect(inputText(changed.sets[0]!.values[0]!, 'kg')).toBe('1O2,5')
    expect(inputText(changed.sets[0]!.values[0]!, 'lb')).toBe('1O2,5')
    expect(inputText(changed.sets[0]!.values[1]!, 'kg')).toBe('8')
  })

  test('is a change like any other, and goes with its set', () => {
    expect(same(withEntry(typo), push)).toBe(false)
    expect(same(withEntry(setValue(typo, 0, 0, bench.sets[0]!.values[0]!)), push)).toBe(true)
    expect(unreadable(withEntry(removeSet(typo, 0)))).toBeUndefined()
  })

  test('keeps the draft from being saved, and says where it is', () => {
    expect(unreadable(push)).toBeUndefined()
    expect(unreadable(withEntry(typo))).toBe('⚠️ Barbell Bench Press: “1O2,5” cannot be read. Type a number.')
    expect(unreadable(withEntry(setValue(typo, 0, 0, { number: 102.5 })))).toBeUndefined()
    expect(unreadable(withEntry(setValue(typo, 0, 0, {})))).toBeUndefined()
  })

  test('a duration, too', () => {
    const typed = setDuration(workout, '1h30')
    expect(typed.durationTyped).toBe('1h30')
    expect(unreadable(typed)).toBe('⚠️ Duration: “1h30” cannot be read. Type minutes or h:mm:ss.')
    const later: SyncWorkout = { ...typed, notes: 'And on' }
    expect(unreadable(later)).toBe(unreadable(typed))
    const corrected = setDuration(typed, '1:30:00')
    expect(corrected).toEqual({ ...workout, durationSeconds: 5400 })
    const { durationSeconds: _, ...untimed } = workout
    expect(setDuration(typed, ' ')).toEqual(untimed)
  })
})

test('a duration is minutes, or a time with colons', () => {
  expect(parseDuration('90')).toEqual({ seconds: 5400 })
  expect(parseDuration('1:30')).toEqual({ seconds: 90 })
  expect(parseDuration('1:30:00')).toEqual({ seconds: 5400 })
  expect(parseDuration('')).toEqual({})
  for (const typed of ['1h30', '90 min', '1.30h', '-5']) expect(parseDuration(typed)).toBeUndefined()
})

test('nothing changes the template it was given', () => {
  const before = JSON.stringify(push)
  const t: SyncTemplate = push
  removeEntry(t, 0)
  moveEntry(t, 3, 1)
  addSet(t.exercises[0]!, undefined)
  expect(JSON.stringify(push)).toBe(before)
})
