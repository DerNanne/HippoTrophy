import { readFileSync } from 'node:fs'
import { describe, expect, test } from 'vitest'
import { parseBackup } from '../src/lib/backup'
import { dayKey } from '../src/lib/calendar'
import {
  MuscleHistory, Progress, activityByDay, exerciseHistories, heat, periods, standardCategories, type Period,
} from '../src/lib/stats'
import { muscleGroups, workoutSetCount } from '../src/lib/training'

/**
 * The app's own numbers for the same backup — see export/README.md. If
 * one of these fails, the web app counts differently from the iPhone.
 */
const file = parseBackup(readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8'))
const expected = JSON.parse(readFileSync(new URL('../../../export/coverage-expected.json', import.meta.url), 'utf8')) as {
  now: string
  workouts: { id: string; day: string; setCount: number }[]
  activity: { day: string; sets: number }[]
  heat: { period: Period; categories: 'all' | 'standard'; start: string | null; muscles: { group: string; main: number; secondary: number; share: number }[] }[]
  progress: { identity: string; metrics: string[]; points: { metric: string; points: { date: string; line: string; mode: string; value: number; setCount: number }[] }[]; records: { date: string; mode: string; side: string; weightKg: number; reps: number }[] }[]
}
const now = new Date(expected.now)

describe('agrees with the app', () => {
  test('each workout is worth the sets the app counts', () => {
    const actual = (file.workouts ?? [])
      .map((w) => ({ id: w.id, day: dayKey(new Date(w.date), 'utc'), setCount: workoutSetCount(w) }))
      .sort((a, b) => a.id.localeCompare(b.id))
    const wanted = expected.workouts.map(({ id, day, setCount }) => ({ id, day, setCount })).sort((a, b) => a.id.localeCompare(b.id))
    expect(actual).toEqual(wanted)
  })

  test('the activity of each day', () => {
    const days = activityByDay(file, 'utc')
    expect([...days].sort().map(([day, sets]) => ({ day, sets }))).toEqual(expected.activity)
  })

  test('the sets of each muscle in every period', () => {
    for (const [name, categories] of [['all', undefined], ['standard', standardCategories]] as const) {
      const history = new MuscleHistory(file, categories)
      for (const period of periods) {
        const wanted = expected.heat.find((h) => h.period === period && h.categories === name)!
        const map = heat(history, period, now, 'utc')
        expect(map.start?.toISOString().replace('.000', '') ?? null, `${name} ${period} start`).toBe(wanted.start)
        for (const muscle of muscleGroups) {
          const want = wanted.muscles.find((m) => m.group === muscle)!
          const sets = map.sets.get(muscle)!
          expect({ muscle, ...sets }, `${name} ${period}`).toEqual({ muscle, main: want.main, secondary: want.secondary })
          expect(map.share(muscle), `${name} ${period} ${muscle} share`).toBeCloseTo(want.share, 12)
        }
      }
    }
  })

  test('the progress of every exercise', () => {
    const histories = exerciseHistories(file)
    expect([...histories.keys()].sort()).toEqual(expected.progress.map((p) => p.identity))
    for (const want of expected.progress) {
      const progress = new Progress(histories.get(want.identity)!)
      expect(progress.metrics, want.identity).toEqual(want.metrics)
      for (const series of want.points) {
        const points = progress.points(series.metric as never)
        expect(points.length, `${want.identity} ${series.metric}`).toBe(series.points.length)
        points.forEach((point, index) => {
          const w = series.points[index]!
          expect(point.date.toISOString().replace('.000', ''), want.identity).toBe(w.date)
          expect([point.line, point.mode, point.setCount], want.identity).toEqual([w.line, w.mode, w.setCount])
          expect(point.value, `${want.identity} ${series.metric}`).toBeCloseTo(w.value, 9)
        })
      }
      const records = progress.records.map((r) => ({
        date: r.date.toISOString().replace('.000', ''), mode: r.mode, side: r.side, weightKg: r.set.weightKg, reps: r.set.reps,
      }))
      expect(records, `${want.identity} records`).toEqual(want.records)
    }
  })
})
