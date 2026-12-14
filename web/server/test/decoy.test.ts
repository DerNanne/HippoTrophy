import { expect, test, vi } from 'vitest'

const derived = vi.hoisted(() => ({ times: 0 }))

// Counts the password hashes made, and makes them as ever.
vi.mock('node:crypto', async (original) => {
  const crypto = await original<typeof import('node:crypto')>()
  const scrypt = (...values: Parameters<typeof crypto.scrypt>): void => {
    derived.times += 1
    crypto.scrypt(...values)
  }
  return { ...crypto, default: { ...crypto, scrypt }, scrypt }
})

const { defaults } = await import('../src/config.ts')
const { start } = await import('../src/service.ts')
const { afterwards, folder, quick, signIn } = await import('./helpers.ts')

test('a name nobody has costs one hash from the first try after a start, like a name somebody has', async () => {
  const path = await folder()
  const config = { ...defaults(path), scrypt: quick, log: () => undefined }
  const server = await start(
    { config, host: '127.0.0.1', port: 0, first: { name: 'alex', password: 'the password of alex' } },
    { lockTimes: { beat: 50, stale: 600, poll: 25 } },
  )
  afterwards(() => server.close())
  const here = { url: `http://127.0.0.1:${server.port}` } as Parameters<typeof signIn>[0]

  // What the start itself made: the first user's hash and the one a made-up name is checked against.
  expect(derived.times).toBe(2)
  expect((await signIn(here, { user: 'nobody', password: 'a guess' })).status).toBe(401)
  expect(derived.times).toBe(3)
  expect((await signIn(here, { user: 'alex', password: 'a guess' })).status).toBe(401)
  expect(derived.times).toBe(4)
})
