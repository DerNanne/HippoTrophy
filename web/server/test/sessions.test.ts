import { readdir, readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { describe, expect, test } from 'vitest'
import { mkdir } from 'node:fs/promises'
import type { Account } from '../src/accounts.ts'
import { Queues } from '../src/queue.ts'
import { lifetimes, Sessions } from '../src/sessions.ts'
import { bench, browser, datasetId, day, device, document, folder, passwordOf, read, sha256, signIn, write, type Bench, type Headers } from './helpers.ts'

async function whoAmI(server: Bench, who: Headers): Promise<{ status: number; body: Record<string, unknown>; cookies: string[] }> {
  const response = await fetch(`${server.url}/api/session`, { headers: who })
  return { status: response.status, body: (await response.json()) as Record<string, unknown>, cookies: response.headers.getSetCookie() }
}

describe('signing in', () => {
  test('the wrong password and a name nobody has get the same no', async () => {
    const server = await bench()
    await server.app.accounts.add('alex', passwordOf('alex'))
    const wrong = await signIn(server, { user: 'alex', password: 'not it' })
    const nobody = await signIn(server, { user: 'sam', password: 'not it' })
    expect(wrong.status).toBe(401)
    expect(nobody.status).toBe(401)
    expect(await wrong.json()).toEqual({ error: 'wrong_login' })
    expect(await nobody.json()).toEqual({ error: 'wrong_login' })
    expect(wrong.headers.getSetCookie()).toEqual([])
  })

  test('a browser gets a cookie that only it sends, only here, only over HTTPS', async () => {
    const server = await bench()
    await server.app.accounts.add('alex', passwordOf('alex'))
    const response = await signIn(server, { user: 'alex', password: passwordOf('alex') })
    expect(response.status).toBe(200)
    expect(await response.json()).toEqual({ user: 'alex', kind: 'cookie', expires: '2026-04-01T10:00:00.000Z' })
    const [cookie] = response.headers.getSetCookie()
    expect(cookie).toMatch(/^__Host-hippotrophy=[0-9a-f-]{36}\.[A-Za-z0-9_-]{43}; Path=\/; Max-Age=2592000; HttpOnly; SameSite=Strict; Secure$/)
  })

  test('without HTTPS in development, the cookie drops what a browser would refuse it for', async () => {
    const server = await bench({ secureCookie: false })
    await server.app.accounts.add('alex', passwordOf('alex'))
    const response = await signIn(server, { user: 'alex', password: passwordOf('alex') })
    expect(response.headers.getSetCookie()[0]).toMatch(/^hippotrophy=\S+; Path=\/; Max-Age=2592000; HttpOnly; SameSite=Strict$/)
  })

  test('the cookie is who is signed in', async () => {
    const server = await bench()
    const alex = await browser(server)
    expect(await whoAmI(server, alex)).toMatchObject({ status: 200, body: { user: 'alex', kind: 'cookie' } })
  })

  test('an iPhone asks for a token and gets no cookie', async () => {
    const server = await bench()
    await server.app.accounts.add('alex', passwordOf('alex'))
    const response = await signIn(server, { user: 'alex', password: passwordOf('alex'), bearer: true })
    expect(response.headers.getSetCookie()).toEqual([])
    const body = (await response.json()) as { token: string; expires: string; kind: string }
    expect(body.kind).toBe('bearer')
    expect(body.expires).toBe('2027-03-02T10:00:00.000Z')
    expect(body.token).toMatch(/^[0-9a-f-]{36}\.[A-Za-z0-9_-]{43}$/)
    expect(await whoAmI(server, { Authorization: `Bearer ${body.token}` })).toMatchObject({ status: 200, body: { user: 'alex', kind: 'bearer' } })
  })

  test('the name is the same name however its capitals are typed', async () => {
    const server = await bench()
    await server.app.accounts.add('alex', passwordOf('alex'))
    const response = await signIn(server, { user: 'Alex', password: passwordOf('alex') })
    expect(response.status).toBe(200)
    expect(((await response.json()) as { user: string }).user).toBe('alex')
  })

  test('a login a proxy in front asks for does not hide the cookie', async () => {
    const server = await bench()
    const alex = await browser(server)
    expect((await whoAmI(server, { ...alex, Authorization: 'Basic YWxleDpub3QgdGhpcyBzZXJ2ZXIncw==' })).status).toBe(200)
    // A token that is none is not helped out by a cookie that holds.
    expect((await whoAmI(server, { ...alex, Authorization: 'Bearer nothing' })).status).toBe(401)
  })

  test('a cookie is no token and a token is no cookie', async () => {
    const server = await bench()
    const cookie = (await browser(server)).Cookie ?? ''
    const token = ((await device(server)).Authorization ?? '').replace('Bearer ', '')
    expect((await whoAmI(server, { Authorization: `Bearer ${cookie.split('=')[1]}` })).status).toBe(401)
    expect((await whoAmI(server, { Cookie: `__Host-hippotrophy=${token}` })).status).toBe(401)
  })

  test('only JSON is taken, so that no page elsewhere can post a form here', async () => {
    const server = await bench()
    await server.app.accounts.add('alex', passwordOf('alex'))
    for (const type of ['application/x-www-form-urlencoded', 'text/plain', 'multipart/form-data']) {
      const response = await fetch(`${server.url}/api/session`, {
        method: 'POST',
        headers: { 'Content-Type': type },
        body: JSON.stringify({ user: 'alex', password: passwordOf('alex') }),
      })
      expect(response.status).toBe(415)
      expect(response.headers.getSetCookie()).toEqual([])
    }
  })

  test('what is not a name and a password is not a login', async () => {
    const server = await bench()
    for (const body of [{}, { user: 'alex' }, { user: 'alex', password: '' }, { user: 7, password: 'x' }, null, 'alex']) {
      expect((await signIn(server, body)).status).toBe(400)
    }
    const broken = await fetch(`${server.url}/api/session`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{"user":' })
    expect(broken.status).toBe(400)
  })
})

describe('who is not signed in', () => {
  const places: Array<[string, string]> = [
    ['GET', '/api/session'],
    ['DELETE', '/api/session'],
    ['GET', '/api/data'],
    ['HEAD', '/api/data'],
    ['PUT', '/api/data'],
    ['GET', '/api/photos'],
    ['GET', `/api/photos/${sha256('a photo')}`],
    ['PUT', `/api/photos/${sha256('a photo')}`],
    ['GET', '/api/history'],
    ['GET', '/api/history/2026-03-02'],
  ]

  test('gets nothing but the version and the login', async () => {
    const server = await bench()
    for (const [method, path] of places) {
      const response = await fetch(`${server.url}${path}`, { method, body: method === 'PUT' ? 'something' : undefined })
      expect([method, path, response.status]).toEqual([method, path, 401])
      expect(response.headers.get('cache-control')).toBe('no-store')
    }
    expect((await fetch(`${server.url}/api/version`)).status).toBe(200)
  })

  test('nor does a key that is no key, or one made to reach another file', async () => {
    const server = await bench()
    await device(server)
    const keys = ['', 'x', '../../accounts.json', `../accounts.${'a'.repeat(43)}`, `00000000-0000-4000-8000-000000000000.${'a'.repeat(43)}`]
    for (const key of keys) {
      expect((await whoAmI(server, { Authorization: `Bearer ${key}` })).status).toBe(401)
      expect((await whoAmI(server, { Cookie: `__Host-hippotrophy=${key}` })).status).toBe(401)
    }
    expect((await whoAmI(server, { Authorization: 'Basic YWxleDp4' })).status).toBe(401)
  })
})

describe('signing out', () => {
  test('ends that session and no other', async () => {
    const server = await bench()
    const phone = await device(server)
    const tablet = await device(server)
    const response = await fetch(`${server.url}/api/session`, { method: 'DELETE', headers: phone })
    expect(response.status).toBe(204)
    expect((await whoAmI(server, phone)).status).toBe(401)
    expect((await whoAmI(server, tablet)).status).toBe(200)
  })

  test('takes the cookie back from a browser', async () => {
    const server = await bench()
    const alex = await browser(server)
    const response = await fetch(`${server.url}/api/session`, { method: 'DELETE', headers: { ...alex, Origin: server.url } })
    expect(response.status).toBe(204)
    expect(response.headers.getSetCookie()[0]).toMatch(/^__Host-hippotrophy=; Path=\/; Max-Age=0;/)
    expect((await whoAmI(server, alex)).status).toBe(401)
  })

  test('a new password signs out every device and browser, and the old one is no login any more', async () => {
    const server = await bench()
    const phone = await device(server)
    const page = await browser(server)
    await server.app.accounts.setPassword('alex', 'another one entirely')
    expect((await whoAmI(server, phone)).status).toBe(401)
    expect((await whoAmI(server, page)).status).toBe(401)
    expect((await signIn(server, { user: 'alex', password: passwordOf('alex') })).status).toBe(401)
    expect((await signIn(server, { user: 'alex', password: 'another one entirely' })).status).toBe(200)
  })

  test('the new password of one account leaves the others signed in', async () => {
    const server = await bench()
    await device(server, 'alex')
    const sam = await device(server, 'sam')
    await server.app.accounts.setPassword('alex', 'another one entirely')
    expect((await whoAmI(server, sam)).status).toBe(200)
  })
})

describe('how long a session holds', () => {
  test('a browser left alone is signed out after 30 days', async () => {
    const server = await bench()
    const alex = await browser(server)
    server.later(30 * day + 1000)
    expect((await whoAmI(server, alex)).status).toBe(401)
  })

  test('one in use is extended, and a browser gets the cookie again with the later end', async () => {
    const server = await bench()
    const alex = await browser(server)
    server.later(12 * 60 * 60 * 1000)
    // Within a day of signing in, nothing is written and nothing sent.
    expect((await whoAmI(server, alex)).cookies).toEqual([])
    server.later(2 * day)
    const used = await whoAmI(server, alex)
    expect(used.status).toBe(200)
    expect(used.body.expires).toBe(new Date(server.now().getTime() + 30 * day).toISOString())
    expect(used.cookies[0]).toMatch(/^__Host-hippotrophy=\S+; Path=\/; Max-Age=2592000; HttpOnly; SameSite=Strict; Secure$/)
    expect(used.cookies[0]?.split(';')[0]).toBe(alex.Cookie)
    // 29 days on it would have been over without that.
    server.later(29 * day)
    expect((await whoAmI(server, alex)).status).toBe(200)
  })

  test('an iPhone that syncs now and then stays signed in for years', async () => {
    const server = await bench()
    const alex = await device(server)
    for (let month = 0; month < 30; month += 1) {
      server.later(30 * day)
      expect((await whoAmI(server, alex)).status).toBe(200)
    }
  })

  test('an iPhone not seen for a year is signed out', async () => {
    const server = await bench()
    const alex = await device(server)
    server.later(366 * day)
    expect((await whoAmI(server, alex)).status).toBe(401)
  })
})

describe('where a write comes from', () => {
  test('a browser that does not say is refused', async () => {
    const server = await bench()
    const alex = await browser(server)
    const response = await write(server, alex, document('one'), null)
    expect(response.status).toBe(403)
    expect(await response.json()).toEqual({ error: 'origin' })
    expect((await read(server, alex)).response.status).toBe(204)
  })

  test('a page elsewhere is refused, whatever it calls itself', async () => {
    const server = await bench()
    const alex = await browser(server)
    const id = await datasetId(server, alex)
    for (const origin of ['https://elsewhere.example.test', `http://${server.host}.example.test`, 'null', 'not an origin']) {
      const response = await write(server, alex, document('one'), null, { datasetId: id, headers: { Origin: origin } })
      expect([origin, response.status]).toEqual([origin, 403])
    }
    const signOut = await fetch(`${server.url}/api/session`, { method: 'DELETE', headers: { ...alex, Origin: 'https://elsewhere.example.test' } })
    expect(signOut.status).toBe(403)
    expect((await whoAmI(server, alex)).status).toBe(200)
  })

  test('the page from here writes', async () => {
    const server = await bench()
    const alex = await browser(server)
    const one = document('one')
    const response = await write(server, alex, one, null, { headers: { Origin: server.url } })
    expect(response.status).toBe(201)
    expect((await read(server, alex)).bytes.equals(one)).toBe(true)
  })

  test('behind a proxy that keeps the name to itself, the name it passes on is the one that counts', async () => {
    const trusting = await bench({ trustProxy: true })
    const alex = await browser(trusting)
    const behind = { Origin: 'https://training.example.test', 'X-Forwarded-Host': 'training.example.test' }
    expect((await write(trusting, alex, document('one'), null, { headers: behind })).status).toBe(201)
    const elsewhere = { Origin: 'https://elsewhere.example.test', 'X-Forwarded-Host': 'training.example.test' }
    expect((await write(trusting, alex, document('two'), null, { headers: elsewhere })).status).toBe(403)

    // Without a proxy to trust, anyone could write that header.
    const plain = await bench()
    const sam = await browser(plain, 'sam')
    expect((await write(plain, sam, document('one'), null, { headers: behind })).status).toBe(403)
  })

  test('reading needs no word on where from', async () => {
    const server = await bench()
    const alex = await browser(server)
    expect((await read(server, alex)).response.status).toBe(204)
    expect((await whoAmI(server, alex)).status).toBe(200)
  })

  test('an app says nothing and writes; a token sent from a page elsewhere is refused', async () => {
    const server = await bench()
    const alex = await device(server)
    const id = await datasetId(server, alex)
    const fromElsewhere = await write(server, alex, document('one'), null, { datasetId: id, headers: { Origin: 'https://elsewhere.example.test' } })
    expect(fromElsewhere.status).toBe(403)
    expect((await write(server, alex, document('one'), null, { datasetId: id })).status).toBe(201)
  })

  test('a login from a page elsewhere is refused before the password is looked at', async () => {
    const server = await bench()
    await server.app.accounts.add('alex', passwordOf('alex'))
    const response = await signIn(server, { user: 'alex', password: passwordOf('alex') }, { Origin: 'https://elsewhere.example.test' })
    expect(response.status).toBe(403)
    expect(response.headers.getSetCookie()).toEqual([])
    expect((await signIn(server, { user: 'alex', password: passwordOf('alex') }, { Origin: server.url })).status).toBe(200)
  })
})

describe('too many wrong logins', () => {
  const limit = { limit: 3, window: 15 * 60 * 1000, waiting: 16 }

  test('hold back the next ones, the right password included, and say for how long', async () => {
    const server = await bench({ attempts: limit })
    await server.app.accounts.add('alex', passwordOf('alex'))
    for (let attempt = 0; attempt < 3; attempt += 1) {
      expect((await signIn(server, { user: 'alex', password: 'not it' })).status).toBe(401)
      server.later(60 * 1000)
    }
    const held = await signIn(server, { user: 'alex', password: passwordOf('alex') })
    expect(held.status).toBe(429)
    // The first of the three was three minutes ago; twelve are left of its fifteen.
    expect(held.headers.get('retry-after')).toBe('720')
    expect(await held.json()).toEqual({ error: 'too_many_attempts', retryAfter: 720 })
    expect(held.headers.getSetCookie()).toEqual([])
  })

  test('are forgotten when their time is over', async () => {
    const server = await bench({ attempts: limit })
    await server.app.accounts.add('alex', passwordOf('alex'))
    for (let attempt = 0; attempt < 3; attempt += 1) await signIn(server, { user: 'alex', password: 'not it' })
    expect((await signIn(server, { user: 'alex', password: passwordOf('alex') })).status).toBe(429)
    server.later(15 * 60 * 1000 + 1)
    expect((await signIn(server, { user: 'alex', password: passwordOf('alex') })).status).toBe(200)
  })

  test('leave those who are signed in alone', async () => {
    const server = await bench({ attempts: limit })
    const alex = await device(server)
    for (let attempt = 0; attempt < 5; attempt += 1) await signIn(server, { user: 'alex', password: 'not it' })
    expect((await whoAmI(server, alex)).status).toBe(200)
  })

  test('right logins do not count, however many', async () => {
    const server = await bench({ attempts: limit })
    await server.app.accounts.add('alex', passwordOf('alex'))
    for (let attempt = 0; attempt < 8; attempt += 1) {
      expect((await signIn(server, { user: 'alex', password: passwordOf('alex') })).status).toBe(200)
    }
  })

  test('what is longer than any name or password can be is no try, and is not counted as one', async () => {
    const server = await bench({ attempts: limit })
    await server.app.accounts.add('alex', passwordOf('alex'))
    for (let attempt = 0; attempt < 8; attempt += 1) {
      expect((await signIn(server, { user: 'alex', password: 'x'.repeat(1025) })).status).toBe(400)
      expect((await signIn(server, { user: 'a'.repeat(65), password: 'a guess' })).status).toBe(400)
    }
    expect((await signIn(server, { user: 'alex', password: passwordOf('alex') })).status).toBe(200)
  })

  test('more of them waiting for the password check than there is room for are told to come back, uncounted', async () => {
    // The real cost, so that a check takes long enough for the others to arrive while it runs.
    const server = await bench({ attempts: { limit: 3, window: 15 * 60 * 1000, waiting: 1 }, scrypt: { N: 2 ** 15, r: 8, p: 1 } })
    await server.app.accounts.add('alex', passwordOf('alex'))
    const answers = await Promise.all(Array.from({ length: 6 }, () => signIn(server, { user: 'alex', password: 'not it' })))
    const statuses = answers.map((answer) => answer.status)
    expect(statuses.filter((status) => status === 401)).toHaveLength(1)
    expect(statuses.filter((status) => status === 503)).toHaveLength(5)
    expect(answers.find((answer) => answer.status === 503)?.headers.get('retry-after')).toBe('2')
    // One wrong try was counted, not six: two more are free before the limit of three holds.
    expect((await signIn(server, { user: 'alex', password: 'not it' })).status).toBe(401)
    expect((await signIn(server, { user: 'alex', password: passwordOf('alex') })).status).toBe(200)
  })

  test('at once do not all slip through before the first has failed', async () => {
    const server = await bench({ attempts: limit })
    await server.app.accounts.add('alex', passwordOf('alex'))
    const answers = await Promise.all(Array.from({ length: 12 }, () => signIn(server, { user: 'alex', password: 'not it' })))
    const statuses = answers.map((answer) => answer.status)
    expect(statuses.filter((status) => status === 401)).toHaveLength(3)
    expect(statuses.filter((status) => status === 429)).toHaveLength(9)
  })

  test('are counted for the address as well: other names from there are held back too', async () => {
    const server = await bench({ attempts: limit })
    await server.app.accounts.add('sam', passwordOf('sam'))
    for (const name of ['alex', 'kim', 'robin']) expect((await signIn(server, { user: name, password: 'a guess' })).status).toBe(401)
    expect((await signIn(server, { user: 'sam', password: passwordOf('sam') })).status).toBe(429)
  })

  test('are counted for the name as well: behind a proxy, another address does not start anew', async () => {
    const server = await bench({ attempts: limit, trustProxy: true })
    await server.app.accounts.add('alex', passwordOf('alex'))
    await server.app.accounts.add('sam', passwordOf('sam'))
    for (const from of ['192.0.2.1', '192.0.2.2', '192.0.2.3']) {
      expect((await signIn(server, { user: 'alex', password: 'not it' }, { 'X-Forwarded-For': from })).status).toBe(401)
    }
    expect((await signIn(server, { user: 'alex', password: passwordOf('alex') }, { 'X-Forwarded-For': '192.0.2.4' })).status).toBe(429)
    // Another name from another address is nobody's wrong login.
    expect((await signIn(server, { user: 'sam', password: passwordOf('sam') }, { 'X-Forwarded-For': '192.0.2.4' })).status).toBe(200)
  })

  test('the address is the one the proxy saw, not one the client wrote in front of it', async () => {
    const server = await bench({ attempts: limit, trustProxy: true })
    await server.app.accounts.add('sam', passwordOf('sam'))
    for (const [index, name] of ['alex', 'kim', 'robin'].entries()) {
      await signIn(server, { user: name, password: 'a guess' }, { 'X-Forwarded-For': `198.51.100.${index}, 192.0.2.9` })
    }
    expect((await signIn(server, { user: 'sam', password: passwordOf('sam') }, { 'X-Forwarded-For': '198.51.100.77, 192.0.2.9' })).status).toBe(429)
  })

  test('without a proxy to trust, what a client says about its address counts for nothing', async () => {
    const server = await bench({ attempts: limit })
    await server.app.accounts.add('sam', passwordOf('sam'))
    for (const [index, name] of ['alex', 'kim', 'robin'].entries()) {
      await signIn(server, { user: name, password: 'a guess' }, { 'X-Forwarded-For': `192.0.2.${index}` })
    }
    expect((await signIn(server, { user: 'sam', password: passwordOf('sam') }, { 'X-Forwarded-For': '192.0.2.200' })).status).toBe(429)
  })
})

describe('what is written down', () => {
  test('is neither the password nor the key of a session', async () => {
    const server = await bench()
    const cookie = ((await browser(server)).Cookie ?? '').split('=')[1] ?? ''
    const token = ((await device(server)).Authorization ?? '').replace('Bearer ', '')

    const accounts = await readFile(join(server.folder, 'accounts.json'), 'utf8')
    expect(accounts).not.toContain(passwordOf('alex'))
    expect(JSON.parse(accounts)).toMatchObject({ version: 1, accounts: [{ name: 'alex', credentials: 1, password: { N: 1024, r: 8, p: 1 } }] })

    const [id] = await readdir(join(server.folder, 'accounts'))
    const sessions = await readFile(join(server.folder, 'accounts', id ?? '', 'sessions.json'), 'utf8')
    for (const key of [cookie, token]) {
      const secret = key.split('.')[1] ?? ''
      expect(secret).toHaveLength(43)
      expect(sessions).not.toContain(secret)
      expect(sessions).toContain(sha256(secret))
    }
  })

  test('lets go of sessions that are over when the next one is written', async () => {
    const server = await bench()
    await browser(server)
    await browser(server)
    server.later(31 * day)
    await browser(server)
    const [id] = await readdir(join(server.folder, 'accounts'))
    const file = JSON.parse(await readFile(join(server.folder, 'accounts', id ?? '', 'sessions.json'), 'utf8')) as { sessions: unknown[] }
    expect(file.sessions).toHaveLength(1)
  })
})

describe('more sessions than an account keeps', () => {
  test('the one ending soonest makes room, and never the one just signing in', async () => {
    const server = await bench()
    const tokens: Headers[] = []
    for (let index = 0; index < 100; index += 1) {
      tokens.push(await device(server))
      server.later(1000)
    }
    // A browser's session ends long before any of the tokens. It is the new one all the same.
    const cookie = await browser(server)
    expect((await whoAmI(server, cookie)).status).toBe(200)
    expect((await whoAmI(server, tokens[0] ?? {})).status).toBe(401)
    expect((await whoAmI(server, tokens[1] ?? {})).status).toBe(200)
    const [id] = await readdir(join(server.folder, 'accounts'))
    const file = JSON.parse(await readFile(join(server.folder, 'accounts', id ?? '', 'sessions.json'), 'utf8')) as { sessions: unknown[] }
    expect(file.sessions).toHaveLength(100)
  })
})

describe('a login that began before the password was changed', () => {
  test('leaves those who signed in with the new one alone, and is itself no session', async () => {
    const root = await folder()
    const now = new Date('2026-03-02T10:00:00Z')
    const sessions = new Sessions((id) => join(root, id), new Queues(), () => now, lifetimes)
    const before: Account = {
      id: 'a1b2c3d4-0000-4000-8000-00000000000a',
      name: 'alex',
      password: { N: 1024, r: 8, p: 1, salt: '', hash: '' },
      credentials: 1,
      createdAt: now.toISOString(),
    }
    const since: Account = { ...before, credentials: 2 }
    const asItIsNow = (): Promise<Account> => Promise.resolve(since)

    const signedInSince = await sessions.open(since, 'bearer')
    // The old password was right when this login was checked. It arrives with the account as it was.
    const late = await sessions.open(before, 'bearer')

    expect(await sessions.find(signedInSince.key, 'bearer', asItIsNow)).toBeDefined()
    expect(await sessions.find(late.key, 'bearer', asItIsNow)).toBeUndefined()
  })
})

describe('a volume that takes no more writes', () => {
  test('still lets those who are signed in read what is kept', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    await write(server, alex, one, null)
    const account = await server.app.accounts.named('alex')
    // Where sessions.json is written beside itself first, something is in the way.
    await mkdir(join(server.folder, 'accounts', account?.id ?? '', 'sessions.json.tmp'))
    // Two days on, the session is due to be written down with its later end.
    server.later(2 * day)
    const { response, bytes } = await read(server, alex)
    expect(response.status).toBe(200)
    expect(bytes.equals(one)).toBe(true)
  })
})
