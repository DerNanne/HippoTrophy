import { afterEach, beforeEach, expect, test, vi } from 'vitest'

/** What this browser keeps between visits. */
let kept: Map<string, string>
beforeEach(() => {
  kept = new Map()
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => kept.get(key) ?? null,
    setItem: (key: string, value: string) => void kept.set(key, value),
  })
})
afterEach(() => vi.unstubAllGlobals())

/** The page loaded anew. */
async function visit() {
  vi.resetModules()
  return import('../src/lib/settings.svelte')
}

test('the pictures are there until somebody hides them, and stay hidden on the next visit', async () => {
  const first = await visit()
  expect(first.settings.pictures).toBe('show')
  first.settings.pictures = 'hide'
  first.save('pictures')
  expect((await visit()).settings.pictures).toBe('hide')
})

test('a choice this version does not know is the default again', async () => {
  kept.set('hippotrophy.pictures', 'large')
  expect((await visit()).settings.pictures).toBe('show')
})

test('a workout is a list until somebody wants it compact', async () => {
  const first = await visit()
  expect(first.settings.compact).toBe('off')
  first.settings.compact = 'on'
  first.save('compact')
  expect((await visit()).settings.compact).toBe('on')
})
