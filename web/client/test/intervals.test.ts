import { expect, test } from 'vitest'
import { readFileSync } from 'node:fs'
import type { BackupFile } from '../src/lib/backup'
import { newEntry } from '../src/lib/editing'
import {
  phasesOf, planned, planOf, planPhases, resultText, roles, settingLabel, standardCoolDown, standardPlan, standardWarmUp, takesTarget,
  totalSeconds, trainsIntervals, type IntervalPlan,
} from '../src/lib/intervals'
import { performance } from '../src/lib/performance'

// The app's `IntervalPlanTests` and `IntervalEntryTests`, as far as the web app does the same.

const coverage = JSON.parse(readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8')) as BackupFile
const bike = coverage.exercises!.find((e) => e.catalogKey === 'exercise-bike-intervals')!
const empty: BackupFile = { formatVersion: 31, exportedAt: '2026-10-01T00:00:00Z' }

test('an exercise has intervals by its fields', () => {
  expect(coverage.exercises!.filter((e) => roles(e.fields)).map((e) => e.name)).toEqual(['Exercise Bike Intervals', 'Treadmill Intervals', 'Cycling Intervals', 'Running Intervals'])
  expect(roles(bike.fields)).toEqual(['round', 'intensity', 'duration', 'result', 'setting', 'target', 'result'])
  expect(roles([{ label: 'Intensity', type: 'text' }, { label: 'Duration', type: 'time' }])).toBeUndefined()
})

test('a plan becomes sets and is read back from them', () => {
  const plan: IntervalPlan = {
    warmUp: standardWarmUp, rounds: 3, coolDown: standardCoolDown,
    block: [{ intensity: 'Medium', seconds: 60, setting: 7, target: 140 }, { intensity: 'All Out', seconds: 20, setting: 12 }, { intensity: 'Easy', seconds: 0 }],
  }
  const entry = planned(newEntry(bike, empty), bike, plan)
  expect(entry.sets).toHaveLength(11)
  expect(entry.sets.every((set) => !set.done)).toBe(true)
  expect(trainsIntervals(entry)).toBe(true)
  expect(settingLabel(entry)).toBe('Level')
  expect(takesTarget(entry)).toBe(true)
  expect(phasesOf(entry)).toEqual(planPhases(plan))
  expect(planOf(phasesOf(entry))).toEqual(plan)
  expect(totalSeconds(plan)).toBe(840)
})

test('another plan keeps the sets that stay, and what else is in them', () => {
  const entry = planned(newEntry(bike, empty), bike, standardPlan)
  entry.sets[1]!.values[3]!.number = 0.4
  const shorter = planned(entry, bike, { ...standardPlan, rounds: 1 })
  expect(shorter.sets.map((s) => s.id)).toEqual(entry.sets.slice(0, 2).map((s) => s.id))
  expect(shorter.sets[1]!.values[3]!.number).toBe(0.4)
  const longer = planned(shorter, bike, { ...standardPlan, rounds: 2 })
  expect(planOf(phasesOf(longer))).toEqual({ ...standardPlan, rounds: 2 })
  expect(new Set(longer.sets.map((s) => s.id)).size).toBe(4)
})

test('one line says the rounds and not the cool-down', () => {
  const entry = planned(newEntry(bike, empty, true), bike, { ...standardPlan, rounds: 2, warmUp: standardWarmUp }, true)
  expect(performance(entry, 'kg')).toBe('2 rounds of Hard 0:30, Easy 1:30 · Total 9:00')
  entry.sets[4]!.done = false
  expect(performance(entry, 'kg')).toBe('1 of 2 rounds of Hard 0:30, Easy 1:30 · Total 7:30')
})

test('reads the intervals the app trained and broke off', () => {
  const entry = coverage.workouts!.flatMap((w) => w.exercises).find((e) => e.catalogKey === 'exercise-bike-intervals')!
  expect(planOf(phasesOf(entry))).toMatchObject({ warmUp: { seconds: 180, setting: 4 }, block: [{ target: 135 }, {}, {}], rounds: 3, coolDown: { seconds: 180 } })
  expect(resultText(entry)).toMatch(/^1 of 3 rounds of Medium 1:00, All Out 0:20, Easy 1:\d\d · Total 6:33$/)
})
