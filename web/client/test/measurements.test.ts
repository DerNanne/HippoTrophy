import { readFileSync } from 'node:fs'
import { expect, test } from 'vitest'
import { parseBackup } from '../src/lib/backup'
import { applied, idKey, stateOf } from '../src/lib/inbox'
import { courseLines, courseMarks, courseRange, energyText, healthImportText, isBareStrengthTraining } from '../src/lib/measurements'
import { activityByDay, bareStrengthDays } from '../src/lib/stats'

const file = parseBackup(readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8'))
const named = (name: string) => file.workouts!.find((w) => w.name === name)!

test('calories read as in the app, the total only where resting is known', () => {
  expect(energyText({ active: 320, resting: 90 })).toBe('320 kcal active · 410 total')
  expect(energyText({ active: 320 })).toBe('320 kcal active')
})

test('a workout says where it is from, each source once', () => {
  const entry = named('Cycling').healthImport!.entries[0]!
  expect(healthImportText({ createdWorkout: true, entries: [{ ...entry, source: 'Ride Log' }, { ...entry, source: 'Ride Log' }] }))
    .toBe('Imported from Apple Health · Ride Log')
  expect(healthImportText({ createdWorkout: false, entries: [{ ...entry, source: 'Apple Watch' }] }))
    .toBe('Includes data from Apple Health · Apple Watch')
})

test('strength training nobody logged a set of still colours its day', () => {
  const bare = named('Strength Training')
  expect(isBareStrengthTraining(bare)).toBe(true)
  expect(isBareStrengthTraining(named('Cycling'))).toBe(false)
  const day = bare.date.slice(0, 10)
  expect([...bareStrengthDays(file, 'utc')]).toEqual([[day, 1]])
  expect(activityByDay(file, 'utc', 'Strength').has(day)).toBe(false)
})

test('what was measured is shown with a workout changed here too', () => {
  const state = stateOf(file)
  const push = [...state.workouts.values()].find((w) => w.durationSeconds === 4140)!
  state.workouts.set(idKey(push.id), { ...push, name: 'Renamed' })
  const shown = applied(file, state).workouts!.find((w) => w.durationSeconds === 4140)!
  const before = file.workouts!.find((w) => w.durationSeconds === 4140)!
  expect(before.heartRate && before.energy).toBeTruthy()
  expect(shown.name).toBe('Renamed')
  expect([shown.heartRate, shown.energy]).toEqual([before.heartRate, before.energy])
})

test('a long break is a short one in the curve', () => {
  const heartRate = {
    average: 100, maximum: 151,
    parts: [
      { startedAt: '2026-10-05T09:00:00Z', secondsPerValue: 10, values: [90, 100, 110, 120, 130, 140] },
      { startedAt: '2026-10-05T09:03:00Z', secondsPerValue: 10, values: [95, 95, 95, 95, 95, 95] },
      { startedAt: '2026-10-05T11:00:00Z', secondsPerValue: 10, values: [100] },
    ],
  }
  // One minute measured, two of a gap, one measured, an hour and more as one.
  expect(courseLines(heartRate).map((line) => line[0]!.minute)).toEqual([0, 3, 5])
  expect(courseRange(heartRate)).toEqual({ low: 80, high: 160 })
  expect(courseMarks(52)).toEqual([0, 15, 30, 45])
  expect(courseMarks(0.5)).toEqual([0])
})
