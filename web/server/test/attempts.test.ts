import { describe, expect, test } from 'vitest'
import { Attempts } from '../src/attempts.ts'

const minute = 60 * 1000

describe('counting tries', () => {
  test('up to the limit nobody waits', () => {
    const attempts = new Attempts(3, 15 * minute)
    for (let at = 0; at < 3; at += 1) {
      expect(attempts.blockedFor(['a'], at)).toBe(0)
      attempts.begin(['a'], at)
    }
    expect(attempts.blockedFor(['a'], 3)).toBe(15 * minute - 3)
  })

  test('the wait ends when the oldest try is the window ago, and then one more is free', () => {
    const attempts = new Attempts(2, 10 * minute)
    attempts.begin(['a'], 0)
    attempts.begin(['a'], 4 * minute)
    expect(attempts.blockedFor(['a'], 5 * minute)).toBe(5 * minute)
    expect(attempts.blockedFor(['a'], 10 * minute)).toBe(0)
    attempts.begin(['a'], 10 * minute)
    expect(attempts.blockedFor(['a'], 11 * minute)).toBe(3 * minute)
  })

  test('each key counts for itself, and the longest wait of them holds', () => {
    const attempts = new Attempts(1, 10 * minute)
    attempts.begin(['address'], 0)
    attempts.begin(['name'], 2 * minute)
    expect(attempts.blockedFor(['other'], 3 * minute)).toBe(0)
    expect(attempts.blockedFor(['address'], 3 * minute)).toBe(7 * minute)
    expect(attempts.blockedFor(['address', 'name'], 3 * minute)).toBe(9 * minute)
  })

  test('a try that turned out right is taken back, and only that one', () => {
    const attempts = new Attempts(2, 10 * minute)
    attempts.begin(['a', 'b'], 0)
    attempts.begin(['a', 'b'], 1)
    attempts.forgive(['a', 'b'], 1)
    expect(attempts.blockedFor(['a', 'b'], 2)).toBe(0)
    attempts.begin(['a'], 2)
    expect(attempts.blockedFor(['a'], 3)).toBe(10 * minute - 3)
    expect(attempts.blockedFor(['b'], 3)).toBe(0)
  })

  test('forgiving what was never counted changes nothing', () => {
    const attempts = new Attempts(1, 10 * minute)
    attempts.begin(['a'], 0)
    attempts.forgive(['a'], 5)
    attempts.forgive(['nobody'], 0)
    expect(attempts.blockedFor(['a'], 6)).toBe(10 * minute - 6)
  })
})

describe('more keys than are kept', () => {
  test('one that is held back stays held back, however many others come after it', () => {
    const attempts = new Attempts(2, 15 * minute)
    attempts.begin(['user:alex'], 1000)
    attempts.begin(['user:alex'], 2000)
    expect(attempts.blockedFor(['user:alex'], 3000)).toBeGreaterThan(0)
    for (let other = 0; other < Attempts.mostKeys + 50; other += 1) attempts.begin([`user:made-up-${other}`], 3000)
    // Until its first try is the window ago, as if nothing had come in between.
    expect(attempts.blockedFor(['user:alex'], 4000)).toBe(1000 + 15 * minute - 4000)
  })

  test('the ones longest untouched are forgotten first: the price of not keeping every name a stranger types', () => {
    const attempts = new Attempts(2, 15 * minute)
    attempts.begin(['user:early'], 1000)
    for (let other = 0; other < Attempts.mostKeys; other += 1) attempts.begin([`user:made-up-${other}`], 2000)
    // `early` had one try of two. It is the oldest and went; its count starts anew.
    attempts.begin(['user:early'], 3000)
    expect(attempts.blockedFor(['user:early'], 3000)).toBe(0)
    // The newest of the others is still counted.
    attempts.begin([`user:made-up-${Attempts.mostKeys - 1}`], 3000)
    expect(attempts.blockedFor([`user:made-up-${Attempts.mostKeys - 1}`], 3000)).toBeGreaterThan(0)
  })
})
