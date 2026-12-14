import { expect, test } from 'vitest'
import type { BackupFile } from '../src/lib/backup'
import { dayKey } from '../src/lib/calendar'
import { activityYears, workoutsByDay } from '../src/lib/stats'

/** The same cases as the app's `ActivityYearsTests`. */
const today = new Date('2026-09-14T12:00:00Z')
const years = (earliest?: string) => activityYears(earliest ? new Date(earliest) : undefined, today, 'utc')

test('every year since the first workout, newest first', () => {
  expect(years('2024-05-02T10:00:00Z').map((y) => y.year)).toEqual([2026, 2025, 2024])
  expect(years().map((y) => y.year)).toEqual([2026])
  expect(years('2028-01-01T10:00:00Z').map((y) => y.year)).toEqual([2026])
})

test('a year holds its own days and no others', () => {
  const all = years('2012-01-01T10:00:00Z')
  const days = all[0]!.columns.flat().filter((d) => d !== undefined)
  expect(days).toHaveLength(365)
  expect(dayKey(days[0]!, 'utc')).toBe('2026-01-01')
  expect(dayKey(days.at(-1)!, 'utc')).toBe('2026-12-31')
  // 1 January 2026 is a Thursday.
  expect(all[0]!.columns[0]!.map((d) => d === undefined)).toEqual([true, true, true, false, false, false, false])
  expect(all[0]!.columns).toHaveLength(53)
  // A leap year starting on a Sunday.
  expect(all.at(-1)!.columns).toHaveLength(54)
})

test('each month is named over the week of its first', () => {
  const { months, columns } = years()[0]!
  expect(months.map((m) => dayKey(m.first, 'utc').slice(5))).toEqual(
    Array.from({ length: 12 }, (_, i) => `${String(i + 1).padStart(2, '0')}-01`))
  expect(columns[months[9]!.column]!.map((d) => dayKey(d!, 'utc'))[0]).toBe('2026-09-28')
})

test("a day's workouts are the category's, earliest first", () => {
  const entry = (exercise: string) => ({
    exercise, instructions: '', notes: '', mode: 'bilateral', effortScale: 'off', assistance: 'unassisted',
    sets: [{ done: true, side: 'both', values: [{ key: 'reps', label: 'Reps', type: 'reps', number: 8 }] }],
  })
  const workout = (id: string, date: string, exercise: string) => ({ id, date, name: id, notes: '', exercises: [entry(exercise)] })
  const file = {
    exercises: [{ name: 'Squat', category: 'Strength' }, { name: 'Rowing', category: 'Cardio' }],
    workouts: [
      workout('evening', '2026-09-03T17:00:00Z', 'Squat'),
      workout('row', '2026-09-03T12:00:00Z', 'Rowing'),
      workout('morning', '2026-09-03T07:00:00Z', 'Squat'),
    ],
  } as unknown as BackupFile
  expect(workoutsByDay(file, 'utc', 'Strength').get('2026-09-03')!.map((w) => w.id)).toEqual(['morning', 'evening'])
  expect([...workoutsByDay(file, 'utc', 'Cardio').values()].flat().map((w) => w.id)).toEqual(['row'])
})
