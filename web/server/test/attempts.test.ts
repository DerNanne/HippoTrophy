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
