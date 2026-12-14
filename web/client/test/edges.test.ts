import { expect, test } from 'vitest'
import { currentFormat, BackupError, parseBackup, readBackup } from '../src/lib/backup'
import { addMonths, dayKey, startOfWeek } from '../src/lib/calendar'
import { estimatedMax } from '../src/lib/stats'
import { zipSync, strToU8 } from 'fflate'

// What coverage-backup.json does not happen to hold.

test('a single rep is its own one-rep max', () => {
  expect(estimatedMax(100, 1)).toBe(100)
  expect(estimatedMax(100, 3)).toBeCloseTo(110, 12)
})

test('a month back from its 31st ends on the last day of the shorter month', () => {
  expect(dayKey(addMonths(new Date('2026-03-31T00:00:00Z'), -1, 'utc'), 'utc')).toBe('2026-02-28')
  expect(dayKey(addMonths(new Date('2024-03-31T00:00:00Z'), -1, 'utc'), 'utc')).toBe('2024-02-29')
  expect(dayKey(addMonths(new Date('2026-01-15T00:00:00Z'), -12, 'utc'), 'utc')).toBe('2025-01-15')
})

test('weeks start on Monday', () => {
  expect(dayKey(startOfWeek(new Date('2026-11-15T12:00:00Z'), 'utc'), 'utc')).toBe('2026-11-09') // a Sunday
  expect(dayKey(startOfWeek(new Date('2026-11-09T00:00:00Z'), 'utc'), 'utc')).toBe('2026-11-09')
})

test('a newer format is refused, not half-read', () => {
  expect(() => parseBackup('{"formatVersion": 32, "exportedAt": "2026-11-13T00:00:00Z"}')).toThrow(BackupError)
  expect(() => parseBackup('{"formatVersion": 25, "exportedAt": "2026-11-13T00:00:00Z"}')).toThrow(/older/)
  expect(() => parseBackup('<html>')).toThrow(/not a HippoTrophy backup/)
})

test('reads the formats from before the watch measured', () => {
  for (const version of [26, 27, 28, 29, 30, 31]) {
    expect(parseBackup(`{"formatVersion": ${version}, "exportedAt": "2026-11-13T00:00:00Z"}`).formatVersion).toBe(currentFormat)
  }
})

test('what format 30 had archived comes back, and a planned workout is deleted', () => {
  const template = (name: string, archived: boolean, plannedFor?: string) => ({ id: name, name, notes: '', archived, plannedFor, exercises: [] })
  const file = parseBackup(JSON.stringify({
    formatVersion: 30, exportedAt: '2026-11-13T00:00:00Z',
    templates: [template('Old', true), template('Push', false), template('Unused', true, '2026-11-01T00:00:00Z')],
  }))
  expect(file.templates!.map((t) => [t.name, t.deletedAt])).toEqual([['Push', undefined], ['Unused', '2026-11-13T00:00:00Z'], ['Old', undefined]])
  expect(file.templates!.some((t) => 'archived' in t)).toBe(false)
})

test("the catalog's heart rate takes its own type, an own exercise's number stays", () => {
  const set = (number: number) => ({ side: 'both', values: [{ key: 'f4', label: 'Heart Rate', type: 'number', number }] })
  const entry = (exercise: string, catalogKey?: string) => ({ exercise, catalogKey, notes: '', mode: 'bilateral', effortScale: 'off', sets: [set(131.6)] })
  const file = parseBackup(JSON.stringify({
    formatVersion: 28, exportedAt: '2026-11-13T00:00:00Z',
    workouts: [{ id: '1', name: '', date: '2026-11-12T00:00:00Z', notes: '', exercises: [entry('Exercise Bike', 'exercise-bike'), entry('My Bike')] }],
  }))
  const values = file.workouts![0]!.exercises.map((e) => e.sets[0]!.values[0]!)
  expect(values.map((v) => [v.type, v.number])).toEqual([['heartRate', 132], ['number', 131.6]])
})

test('reads the ZIP the sync uploads, with photos or without', () => {
  const json = '{"formatVersion": 26, "exportedAt": "2026-11-13T00:00:00Z", "workouts": []}'
  const bare = readBackup(zipSync({ 'backup.json': strToU8(json) }, { level: 0 }))
  expect(bare.file.formatVersion).toBe(currentFormat)
  expect(bare.photos.size).toBe(0)
  const withPhoto = readBackup(zipSync({ 'backup.json': strToU8(json), 'photos/1.jpg': new Uint8Array([1, 2]) }, { level: 0 }))
  expect([...withPhoto.photos.keys()]).toEqual(['photos/1.jpg'])
  expect(readBackup(strToU8(json)).file.workouts).toEqual([])
  expect(() => readBackup(zipSync({ 'other.json': strToU8(json) }))).toThrow(/no backup.json/)
})
