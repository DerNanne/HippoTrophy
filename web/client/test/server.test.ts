import { readFileSync } from 'node:fs'
import { describe, expect, test } from 'vitest'
import { backupView, photoName } from '../src/lib/backupView'
import type { SyncDocument } from '../src/lib/document'
import { photoOf, type Loaded } from '../src/lib/load'
import { Page } from '../src/lib/page.svelte'
import { Server } from '../src/lib/server'
import { browser, syncServer } from './syncServer'

/** The page on the sync server, from the sign-in to what the tabs show — against the server itself. */
const sample = () => JSON.parse(readFileSync(new URL('../../../export/coverage-document.json', import.meta.url), 'utf8')) as SyncDocument

const noBackup = () => Promise.reject(new Error('looked for a backup'))

async function bench(change: Parameters<typeof syncServer>[0] = {}) {
  const server = await syncServer(change)
  const tab = browser(server.origin)
  return { server, tab, page: new Page(new Server(server.origin, tab.send), noBackup) }
}

/** With a document there and somebody signed in. */
async function signedIn() {
  const all = await bench()
  const phone = await all.server.iPhone()
  await phone.write(sample())
  await all.page.refresh()
  expect(await all.page.signIn('alex', all.server.password)).toBeUndefined()
  return { ...all, phone }
}

describe('signing in', () => {
  test('is asked for before anything is shown', async () => {
    const { page, server } = await bench()
    await (await server.iPhone()).write(sample())
    await page.refresh()
    expect(page).toMatchObject({ asksToSignIn: true, data: undefined, user: undefined, problem: undefined, loading: false })
  })

  test('shows the document as the backup it would be, to read only', async () => {
    const { page } = await signedIn()
    const { file } = page.data!
    expect(file).toEqual(backupView(sample(), new Date(file.exportedAt)))
    expect(page.data).toMatchObject({ user: 'alex', readOnly: true, inbox: { waiting: [], conflicts: [] } })
    expect(page).toMatchObject({ asksToSignIn: false, user: 'alex', problem: undefined })
  })

  test('goes on with the session the browser kept', async () => {
    const { server, tab } = await signedIn()
    const later = new Page(new Server(server.origin, tab.send), noBackup)
    await later.refresh()
    expect(later.asksToSignIn).toBe(false)
    expect(later.data?.user).toBe('alex')
  })

  test('says why not', async () => {
    const { page, server } = await bench({ attempts: { limit: 2, window: 15 * 60 * 1000, waiting: 16 } })
    await page.refresh()
    const wrong = 'The server did not accept the user name or password.'
    expect(await page.signIn('alex', 'wrong')).toBe(wrong)
    expect(await page.signIn('alex', 'x'.repeat(2000))).toBe(wrong)
    expect(await page.signIn('nobody', 'wrong')).toBe(wrong)
    expect(await page.signIn('alex', server.password)).toBe('Too many wrong passwords. The server takes the next one in 15 minutes.')
    expect(page).toMatchObject({ asksToSignIn: true, data: undefined })
    await server.stop()
    expect(await page.signIn('alex', server.password)).toBe('The server could not be reached.')
  })

  test('says so when the server is known under another name than the page', async () => {
    const { server } = await bench()
    const elsewhere = browser('https://training.example.com')
    const page = new Page(new Server(server.origin, elsewhere.send), noBackup)
    await page.refresh()
    expect(await page.signIn('alex', server.password)).toMatch(/reverse proxy/)
  })

  test('says so when the browser does not keep the cookie', async () => {
    const { server } = await bench()
    const page = new Page(new Server(server.origin, browser(server.origin, { keepsCookies: false }).send), noBackup)
    await page.refresh()
    expect(await page.signIn('alex', server.password)).toMatch(/https:\/\//)
    expect(page.asksToSignIn).toBe(true)
  })

  test('does not blame the browser when the server is gone right after', async () => {
    const { server, tab } = await bench()
    const send: typeof tab.send = async (address, request) => {
      const response = await tab.send(address, request)
      if (request?.method === 'POST') await server.stop()
      return response
    }
    const page = new Page(new Server(server.origin, send), noBackup)
    await page.refresh()
    expect(await page.signIn('alex', server.password)).toBeUndefined()
    expect(page.problem?.message).toBe('The server could not be reached.')
    expect(page.asksToSignIn).toBe(true)
  })

  test('says so when too many are waiting', async () => {
    const { page, server } = await bench({ attempts: { limit: 10, window: 15 * 60 * 1000, waiting: 0 } })
    await page.refresh()
    expect(await page.signIn('alex', server.password)).toBe('The server has a lot to do right now. Try again in a moment.')
  })
})

describe('signing out', () => {
  test('takes everything off the page and ends the session on the server', async () => {
    const { page, server, tab } = await signedIn()
    const kept = tab.cookie()!
    await page.signOut()
    expect(page).toMatchObject({ asksToSignIn: true, data: undefined, user: undefined })
    expect(tab.cookie()).toBeUndefined()
    expect((await fetch(`${server.origin}/api/data`, { headers: { Cookie: kept } })).status).toBe(401)
  })

  test('is not undone by an answer that was still on its way', async () => {
    const { page } = await signedIn()
    const late = page.refresh()
    await Promise.all([page.signOut(), late])
    expect(page).toMatchObject({ asksToSignIn: true, data: undefined, loading: false })
  })

  test('that does not reach the server leaves the page as it is and says so', async () => {
    const { page, server } = await signedIn()
    await server.stop()
    await page.signOut()
    expect(page.problem?.message).toBe('The server could not be reached.')
    expect(page).toMatchObject({ asksToSignIn: false, user: 'alex' })
    expect(page.data).toBeDefined()
  })

  test('that the server refuses leaves the page as it is too', async () => {
    const { server, tab } = await signedIn()
    const send: typeof tab.send = async (address, request) =>
      request?.method === 'DELETE' ? new Response('', { status: 500 }) : tab.send(address, request)
    const page = new Page(new Server(server.origin, send), noBackup)
    await page.refresh()
    await page.signOut()
    expect(page.problem?.message).toBe('The server answered with error 500.')
    expect(page).toMatchObject({ asksToSignIn: false, user: 'alex' })
  })

  test('works where the session has ended already', async () => {
    const { page, server } = await signedIn()
    await server.app.accounts.setPassword('alex', 'another horse')
    await page.signOut()
    expect(page).toMatchObject({ asksToSignIn: true, data: undefined, problem: undefined })
  })

  test('between two requests of one visit is noticed too', async () => {
    const { server, tab } = await signedIn()
    const send: typeof tab.send = async (address, request) => {
      const response = await tab.send(address, request)
      if (new URL(address).pathname === '/api/session') await server.app.accounts.setPassword('alex', 'another horse')
      return response
    }
    const page = new Page(new Server(server.origin, send), noBackup)
    await page.refresh()
    expect(page).toMatchObject({ asksToSignIn: true, user: undefined, data: undefined, problem: undefined })
  })

  test('elsewhere, or by a new password, is noticed on coming back', async () => {
    const { page, server } = await signedIn()
    await server.app.accounts.setPassword('alex', 'another horse')
    await page.comeBack()
    expect(page).toMatchObject({ asksToSignIn: true, data: undefined, user: undefined, problem: undefined })
  })
})

describe('coming back to the page', () => {
  test('leaves what is there while there is nothing new', async () => {
    const { page } = await signedIn()
    const before = page.data
    await page.comeBack()
    expect(page.data).toBe(before)
    expect(page.problem).toBeUndefined()
  })

  test('shows what a device wrote since', async () => {
    const { page, phone } = await signedIn()
    const next = sample()
    const [id, workout] = Object.entries(next.workouts)[0]!
    workout.name = 'Changed on the iPhone'
    next.stamps.workouts[id] = '2027-01-02T03:04:05Z'
    const revision = await phone.write(next)
    await page.comeBack()
    expect(page.data!.file.workouts!.map((w) => w.name)).toContain('Changed on the iPhone')
    expect(page.data!.synced).toMatchObject({ revision, changedAt: '2027-01-02T03:04:05Z' })
  })

  test('asks nothing while nobody is signed in', async () => {
    const { page, tab } = await bench()
    await page.refresh()
    const before = tab.asked.length
    await page.comeBack()
    expect(tab.asked.length).toBe(before)
  })

  test('asks once, however many events say so', async () => {
    const { page, tab } = await signedIn()
    const before = tab.asked.length
    await Promise.all([page.comeBack(), page.comeBack()])
    expect(tab.asked.slice(before)).toEqual(['GET /api/session', 'GET /api/data'])
  })

  test('keeps what was loaded when the server is gone, and says so', async () => {
    const { page, server } = await signedIn()
    const before = page.data
    await server.stop()
    await page.comeBack()
    expect(page.data).toBe(before)
    expect(page).toMatchObject({ user: 'alex', asksToSignIn: false, loading: false })
    expect(page.problem).toEqual({
      message: 'The server could not be reached.',
      hint: 'Check whether you are in a network that leads there, then reload.',
    })
  })

  test('keeps what was loaded when the server fails, and says so', async () => {
    const { server, tab } = await signedIn()
    let failing = false
    const send: typeof tab.send = async (address, request) =>
      failing && new URL(address).pathname === '/api/data' ? new Response('', { status: 500 }) : tab.send(address, request)
    const page = new Page(new Server(server.origin, send), noBackup)
    await page.refresh()
    const before = page.data
    expect(before).toBeDefined()
    failing = true
    await page.comeBack()
    expect(page.problem?.message).toBe('The server answered with error 500.')
    expect(page.data).toBe(before)
  })

  test('never shows one person what is another one’s', async () => {
    const { page, server, tab } = await signedIn()
    await server.app.accounts.add('sam', server.password)
    // Signed in as somebody else in another tab: the cookie is the browser's, not the page's.
    await new Server(server.origin, tab.send).signIn('sam', server.password)
    await page.comeBack()
    expect(page).toMatchObject({ user: 'sam', data: undefined })
    expect(page.problem?.message).toBe('There is nothing here yet.')
  })

  test('nor where theirs cannot be read, or is the same revision', async () => {
    const { page, server, tab } = await signedIn()
    const elsewhere = new Server(server.origin, tab.send)
    await server.app.accounts.add('sam', server.password)
    await server.app.accounts.add('kim', server.password)
    await (await server.iPhone('sam')).write({ ...sample(), syncFormat: 4 }, 4)
    await (await server.iPhone('kim')).write(sample())
    await elsewhere.signIn('sam', server.password)
    const before = page.data!
    await page.comeBack()
    expect(page).toMatchObject({ user: 'sam', data: undefined })
    page.data = before
    await elsewhere.signIn('kim', server.password)
    await page.comeBack()
    expect(page.data).toMatchObject({ user: 'kim', synced: { revision: before.synced!.revision } })
  })
})

describe('what there is to read', () => {
  test('nothing, before an iPhone has connected', async () => {
    const { page, server } = await bench()
    await page.refresh()
    expect(await page.signIn('alex', server.password)).toBeUndefined()
    expect(page.problem?.message).toBe('There is nothing here yet.')
    expect(page.problem?.hint).toContain(server.origin)
    expect(page).toMatchObject({ user: 'alex', asksToSignIn: false, data: undefined })
  })

  test('nothing newer than this web app reads', async () => {
    const { page, phone } = await signedIn()
    const before = page.data
    await phone.write({ ...sample(), syncFormat: 4 }, 4)
    await page.comeBack()
    expect(page.problem?.message).toMatch(/Update HippoTrophy Web/)
    expect(page.data).toBe(before)
  })

  test('nothing that does not add up', async () => {
    const { page, phone } = await signedIn()
    const next = sample()
    const entry = Object.values(next.workouts).flatMap((w) => w.exercises)[0]!
    entry.exercise = { own: '00000000-0000-4000-8000-00000000dead' }
    delete entry.name
    await phone.write(next)
    await page.comeBack()
    expect(page.problem?.message).toBe('What is on the server does not add up.')
    expect(page.problem?.hint).toContain(entry.id)
  })

  test('the photos, where the server has them', async () => {
    const { page, phone, tab } = await signedIn()
    const bytes = new Uint8Array([0xff, 0xd8, 0xff, 1, 2, 3])
    const hash = await phone.addPhoto(bytes)
    const address = photoOf(page.data!, photoName(hash)) as string
    const response = await tab.send(address)
    expect(new Uint8Array(await response.arrayBuffer())).toEqual(bytes)
    expect((await fetch(address)).status).toBe(401)
  })
})

describe('on Apache', () => {
  const backup: Loaded = { user: 'alex', file: { formatVersion: 31, exportedAt: '2026-01-01T00:00:00Z' }, photos: new Map(), inbox: { waiting: [], conflicts: [] }, readOnly: false }
  /** What stands in for Apache: it knows nothing under /api. */
  const answering = (status: number, body = '') => {
    const asked: string[] = []
    const send = async (address: URL) => {
      asked.push(address.pathname)
      return new Response(body, { status })
    }
    return { asked, server: new Server('http://127.0.0.1:1', send) }
  }

  test.each([[404, 'Not Found'], [200, '<!doctype html>'], [200, '{"name":"something else"}']])(
    'the backup is read, and nobody asked to sign in (%i %s)',
    async (status, body) => {
      const { asked, server } = answering(status, body)
      const page = new Page(server, async () => backup)
      await page.refresh()
      expect(page).toMatchObject({ data: backup, asksToSignIn: false, user: undefined, problem: undefined })
      await page.refresh()
      expect(asked).toEqual(['/api/version'])
    },
  )

  test('coming back loads nothing: it would be the whole backup each time', async () => {
    let loaded = 0
    const page = new Page(answering(404).server, async () => (loaded++, backup))
    await page.refresh()
    await page.comeBack()
    expect(loaded).toBe(1)
  })

  test('a server that fails is not taken for it, and asked again', async () => {
    let status = 502
    const page = new Page(new Server('http://127.0.0.1:1', async () => new Response('', { status })), async () => backup)
    await page.refresh()
    expect(page.problem?.message).toBe('The server answered with error 502.')
    expect(page.data).toBeUndefined()
    status = 404
    await page.refresh()
    expect(page).toMatchObject({ data: backup, problem: undefined })
  })

  test('a photo is the bytes that came with the backup', () => {
    const bytes = new Uint8Array([1])
    expect(photoOf({ ...backup, photos: new Map([['photos/1.jpg', bytes]]) }, 'photos/1.jpg')).toBe(bytes)
  })
})
