import { describe, expect, test } from 'vitest'
import { setEffort, setEffortScale } from '../src/lib/editing'
import { effortLabel } from '../src/lib/effort'
import type { SyncEntry } from '../src/lib/sync'

const entry = (): SyncEntry => ({
  exercise: 'Row', notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'rir',
  sets: [{ side: 'both', done: true, effort: 1.5, values: [] }, { side: 'both', done: true, values: [] }],
})

describe('effort', () => {
  test('reads a value through its scale', () => {
    expect(effortLabel('levels', 2)).toBe('Hard')
    expect(effortLabel('rir', 0.5)).toBe('RIR 0.5')
    expect(effortLabel('rir', 0.3)).toBeUndefined()
    expect(effortLabel('levels', 7)).toBeUndefined()
    expect(effortLabel('off', 1)).toBeUndefined()
    expect(effortLabel('rir', undefined)).toBeUndefined()
  })

  test('sets and clears one set only', () => {
    const rated = setEffort(entry(), 1, 2)
    expect(rated.sets.map((s) => s.effort)).toEqual([1.5, 2])
    expect(setEffort(rated, 0, undefined).sets.map((s) => s.effort)).toEqual([undefined, 2])
  })

  test('another scale clears the ratings, which mean nothing on it', () => {
    expect(setEffortScale(entry(), 'levels').sets.every((s) => s.effort == null)).toBe(true)
    expect(setEffortScale(entry(), 'rir').sets[0]!.effort).toBe(1.5)
  })
})
