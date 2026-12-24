import { createHash } from 'node:crypto'
import { mkdtemp, rm } from 'node:fs/promises'
import { createServer } from 'node:http'
import type { AddressInfo } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { gzipSync, strToU8 } from 'fflate'
import { onTestFinished } from 'vitest'
import { createApp } from '../../server/src/app.ts'
import { defaults, type Config } from '../../server/src/config.ts'
import { readDocument, type SyncDocument } from '../src/lib/document'

/**
 * The sync server itself, on a port of its own and with a folder of its own,
 * so that what the web app expects of it is what it does.
 */
export async function syncServer(change: Partial<Config> = {}) {
  const folder = await mkdtemp(join(tmpdir(), 'hippotrophy-web-test-'))
  const config: Config = {
    ...defaults(folder),
    // Cheap on purpose, and a cookie that goes over plain HTTP: this is about what is said, not how it is kept.
    scrypt: { N: 2 ** 10, r: 8, p: 1 },
    secureCookie: false,
    log: () => undefined,
    ...change,
  }
  const app = createApp(config)
  const server = createServer(app.handler)
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const stop = () =>
    new Promise<void>((resolve) => {
      server.close(() => resolve())
      server.closeAllConnections()
    })
  onTestFinished(async () => {
    await stop()
    await rm(folder, { recursive: true, force: true })
  })
  const origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`
  const password = 'correct horse'
  await app.accounts.add('alex', password)

  /** Signed in as an iPhone is, writing what it would write: the same document as the same bytes, whenever. */
  async function iPhone(user = 'alex') {
    const answer = await fetch(`${origin}/api/session`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ user, password, bearer: true }),
    })
    const { token } = (await answer.json()) as { token: string }
    const Authorization = `Bearer ${token}`
    let tag: string | undefined
    return {
      /** What is on the server, to go on from. */
      async read(): Promise<SyncDocument> {
        const response = await fetch(`${origin}/api/data`, { headers: { Authorization } })
        tag = response.headers.get('ETag')!
        return readDocument(new Uint8Array(await response.arrayBuffer()))
      },
      async write(document: object, syncFormat = 3): Promise<string> {
        const state = await fetch(`${origin}/api/data`, { method: 'HEAD', headers: { Authorization } })
        const response = await fetch(`${origin}/api/data`, {
          method: 'PUT',
          headers: {
            Authorization,
            'X-Dataset-Id': state.headers.get('X-Dataset-Id')!,
            'X-Sync-Format': String(syncFormat),
            ...(tag === undefined ? { 'If-None-Match': '*' } : { 'If-Match': tag }),
          },
          body: Buffer.concat([Buffer.from('{"photos":[]}\n'), gzipSync(strToU8(JSON.stringify(document)), { mtime: 0 })]),
        })
        if (!response.ok) throw new Error(`${response.status} ${await response.text()}`)
        return (tag = response.headers.get('ETag')!)
      },
      async addPhoto(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
        const hash = createHash('sha256').update(bytes).digest('hex')
        const response = await fetch(`${origin}/api/photos/${hash}`, { method: 'PUT', headers: { Authorization }, body: bytes })
        if (!response.ok) throw new Error(String(response.status))
        return hash
      },
    }
  }

  return { origin, password, app, iPhone, stop }
}

/**
 * `fetch` as a browser does it for a page at `origin`: it keeps the cookie it
 * is given, sends it along, and says of a write where the page is from.
 */
export function browser(origin: string, { keepsCookies = true } = {}) {
  let cookie: string | undefined
  const asked: string[] = []
  const send = async (address: URL | string, request: RequestInit = {}): Promise<Response> => {
    const method = request.method ?? 'GET'
    asked.push(`${method} ${new URL(address).pathname}`)
    const headers = new Headers(request.headers)
    if (cookie) headers.set('Cookie', cookie)
    if (method !== 'GET' && method !== 'HEAD') headers.set('Origin', origin)
    const response = await fetch(address, { ...request, headers })
    for (const set of response.headers.getSetCookie()) {
      const [pair, ...rest] = set.split('; ')
      if (keepsCookies) cookie = rest.includes('Max-Age=0') ? undefined : pair
    }
    return response
  }
  return { send, asked, cookie: () => cookie }
}
