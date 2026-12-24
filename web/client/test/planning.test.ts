import { expect, test } from 'vitest'
import { dayLabel, onDay, plannedByDay, plannedCopy, tidied } from '../src/lib/planning'
import type { SyncTemplate } from '../src/lib/sync'
import { emptyDocument } from './documents'

// The app's `PlannedWorkoutsTests`, as far as the web app does the same.

const legs: SyncTemplate = { id: 'A', name: 'Legs', notes: '', exercises: [] }

test('planned workouts come by their day, two on one day in their order', () => {
  const on = (name: string, plannedFor?: string) => ({ ...legs, name, plannedFor })
  const all = [on('A'), on('Friday', '2026-10-30T00:00:00Z'), on('Monday', '2026-10-26T00:00:00Z'), on('Monday too', '2026-10-26T00:00:00Z')]
  expect(plannedByDay(all).map((t) => t.name)).toEqual(['Monday', 'Monday too', 'Friday'])
})

test('a planned copy is another template for today, and the day can go again', () => {
  const copy = plannedCopy(legs, new Date('2026-10-27T09:00:00Z'), 'utc')
  expect(copy).toEqual({ ...legs, id: copy.id, plannedFor: '2026-10-27T00:00:00Z' })
  expect(copy.id).not.toBe(legs.id)
  expect(onDay(copy, undefined)).toEqual({ ...legs, id: copy.id })
  expect(onDay(legs, '2026-10-28T00:00:00Z').plannedFor).toBe('2026-10-28T00:00:00Z')
})

test('one that is in Recently Deleted already keeps the day it went there', () => {
  const document = emptyDocument()
  document.templates.t = { name: 'Legs', notes: '', plannedFor: '2026-10-03', deletedAt: '2026-10-05T09:00:00Z', exercises: [] }
  expect(tidied(document, new Date('2026-12-01T09:00:00Z'), 'utc')).toBe(document)
})

test('says the day as the badge in the app does', () => {
  const label = (day: string) => dayLabel(`${day}T00:00:00Z`, new Date('2026-10-27T08:00:00Z'), 'utc', 'en-US')
  expect(label('2026-10-27')).toBe('Today')
  expect(label('2026-10-28')).toBe('Tomorrow')
  expect(label('2026-10-29')).toBe('Thu')
  expect(label('2026-11-02')).toBe('Mon')
  expect(label('2026-11-03')).toBe('Nov 3')
  expect(label('2026-10-26')).toBe('Yesterday')
  expect(label('2026-10-25')).toBe('Oct 25')
  expect(label('2025-12-30')).toBe('Dec 30, 2025')
})
