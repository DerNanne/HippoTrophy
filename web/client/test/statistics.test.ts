import { readFileSync } from 'node:fs'
import { expect, test } from 'vitest'
import { parseBackup, type EntryRecord } from '../src/lib/backup'
import { age, performance } from '../src/lib/performance'
import { MuscleHistory } from '../src/lib/stats'

const file = parseBackup(readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8'))
const entry = (mode: string, sets: [string, number | undefined, number | undefined][], assisted = false): EntryRecord => ({
  exercise: 'Row', notes: '', mode, effortScale: 'off', assistance: assisted ? 'machine' : 'unassisted',
  sets: sets.map(([side, kg, reps]) => ({
    side, done: true,
    values: [
      { key: 'weight', label: assisted ? 'Assist' : 'Weight', type: assisted ? 'assistance' : 'weight', ...(kg != null ? { number: kg } : {}) },
      { key: 'reps', label: 'Reps', type: 'reps', ...(reps != null ? { number: reps } : {}) },
    ],
  })),
}) as EntryRecord

test('writes what an entry did as the app does', () => {
  expect(performance(entry('bilateral', [['both', 60, 8], ['both', 60, 8], ['both', 62.5, 6]]), 'kg')).toBe('2×8 @ 60 kg · 1×6 @ 62.5 kg')
  expect(performance(entry('bilateral', [['both', 0, 12], ['both', 0, 12]]), 'kg')).toBe('2×12')
  expect(performance(entry('oneSided', [['both', 20, 10]]), 'kg')).toBe('1×10 @ 20 kg per side')
  expect(performance(entry('perSide', [['left', 20, 10], ['right', 20, 9]]), 'kg')).toBe('L 1×10 @ 20 kg — R 1×9 @ 20 kg')
  expect(performance(entry('bilateral', [['both', 15, 8]], true), 'kg')).toBe('1×8 @ 15 kg assist')
  expect(performance(entry('bilateral', [['both', undefined, undefined]]), 'kg')).toBeUndefined()
})

test('says how long ago, then the date', () => {
  const now = new Date(2026, 10, 22, 12)
  expect(age(new Date(2026, 10, 22, 7), now)).toBe('today')
  expect(age(new Date(2026, 10, 21, 23), now)).toBe('yesterday')
  expect(age(new Date(2026, 10, 17), now)).toBe('5 days ago')
  expect(age(new Date(2026, 9, 25), now)).toBe('4 weeks ago')
  expect(age(new Date(2026, 7, 1), now)).toMatch(/Aug/)
})

test('a muscle has its workouts newest first, twelve weeks of sets and a last day trained', () => {
  const history = new MuscleHistory(file, undefined)
  const workouts = history.workouts('quads')
  expect(workouts.length).toBeGreaterThan(0)
  expect(workouts.map((w) => w.date.getTime())).toEqual([...workouts.map((w) => w.date.getTime())].sort((a, b) => b - a))
  const now = new Date('2026-10-03T12:00:00Z')
  const weeks = history.weeks('quads', 12, now, 'utc')
  expect(weeks).toHaveLength(12)
  expect(weeks.at(-1)!.start.toISOString()).toBe('2026-09-28T00:00:00.000Z')
  // The weeks add up to the sets since the first of them.
  const total = history.sets('quads', weeks[0]!.start)
  expect(weeks.reduce((n, w) => n + w.sets.main, 0)).toBe(total.main)
  expect(weeks.reduce((n, w) => n + w.sets.secondary, 0)).toBe(total.secondary)
  expect(history.lastTrained('quads')!.getTime()).toBe(Math.max(...workouts.filter((w) => w.sets.main + w.sets.secondary > 0).map((w) => w.date.getTime())))
})

test('progress in words, and Per Side only where both kinds were logged', async () => {
  const { Progress, metricText, recordText, sourceText } = await import('../src/lib/stats')
  const logged = (mode: string, day: number, sets: [number, number][]) => ({
    entry: entry(mode, sets.map(([kg, r]) => ['both', kg, r] as [string, number, number])),
    workout: { id: `w${day}`, name: '', date: `2026-10-0${day}T10:00:00Z`, notes: '', exercises: [] },
    date: new Date(`2026-10-0${day}T10:00:00Z`),
    identity: 'own:row',
  })
  const bilateral = new Progress([logged('bilateral', 1, [[60, 8], [62.5, 6]])])
  expect(bilateral.canCompareSides).toBe(false)
  const both = new Progress([logged('bilateral', 1, [[60, 8]]), logged('oneSided', 2, [[25, 10]])])
  expect(both.canCompareSides).toBe(true)
  // A shared weight and one side's each have a record, the one logged last first.
  expect(both.records.map((r) => recordText(r, 'kg'))).toEqual(['25 kg × 10', '60 kg × 8'])
  const [point] = bilateral.points('estimatedMax')
  expect(metricText('estimatedMax', point!.value, 'kg')).toBe('≈ 76 kg')
  expect(sourceText(point!, 'kg')).toBe('60 kg × 8')
  expect(sourceText(bilateral.points('volume')[0]!, 'kg')).toBe('2 sets')
  expect(metricText('mostReps', 8, 'kg')).toBe('8 reps')
})
