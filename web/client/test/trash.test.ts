import { expect, test } from 'vitest'
import { daysLeft, deleted, restored } from '../src/lib/trash'
import type { SyncTemplate } from '../src/lib/sync'

// The app's `TrashTests` and `DayVariantsTests`, as far as the web app does the same.

const push: SyncTemplate = { id: 'A', name: 'Push', notes: '', exercises: [] }

test('counts down by the day', () => {
  const left = (now: string) => daysLeft('2026-03-01T22:00:00Z', new Date(now), 'utc')
  expect(left('2026-03-01T23:00:00Z')).toBe(90)
  expect(left('2026-03-02T01:00:00Z')).toBe(89)
  expect(left('2026-05-29T23:00:00Z')).toBe(1)
  expect(left('2026-05-30T01:00:00Z')).toBe(0)
  expect(left('2026-12-01T01:00:00Z')).toBe(0)
  expect(left('2026-02-01T01:00:00Z')).toBe(90)
})

test('a deleted template comes back as it was', () => {
  const away = deleted(push, new Date('2026-10-27T09:00:00.500Z'))
  expect(away.deletedAt).toBe('2026-10-27T09:00:00Z')
  expect(restored(away)).toEqual(push)
})

test('a planned workout comes back as today\'s, unless its day is still to come', () => {
  const now = new Date('2026-10-27T09:00:00Z')
  const on = (plannedFor: string) => restored({ ...push, plannedFor, deletedAt: '2026-10-27T08:00:00Z' }, now, 'utc').plannedFor
  expect(on('2026-09-01T00:00:00Z')).toBe('2026-10-27T00:00:00Z')
  expect(on('2026-10-27T00:00:00Z')).toBe('2026-10-27T00:00:00Z')
  expect(on('2026-10-30T00:00:00Z')).toBe('2026-10-30T00:00:00Z')
})
