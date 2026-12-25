import { expect, test } from 'vitest'
import { syncDate } from '../src/lib/sync'

test('a date is to the second, in UTC', () => {
  expect(syncDate(new Date('2026-11-15T10:00:00.123Z'))).toBe('2026-11-15T10:00:00Z')
})
