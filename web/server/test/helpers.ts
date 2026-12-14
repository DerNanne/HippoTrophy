import { createHash } from 'node:crypto'
import { mkdtemp, rm } from 'node:fs/promises'
import { createServer, request, type IncomingHttpHeaders } from 'node:http'
import type { AddressInfo } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { gzipSync } from 'node:zlib'
import { afterEach, expect } from 'vitest'
import { createApp, type App } from '../src/app.ts'
import { defaults, type Config } from '../src/config.ts'

/** Cheap on purpose: the tests sign in hundreds of times. The real cost is in accounts.ts. */
export const quick = { N: 2 ** 10, r: 8, p: 1 }

export interface Bench {
  url: string
  host: string
  folder: string
  config: Config
  app: App
  /** Sets the server's clock. */
  at(moment: string): void
  /** Moves the server's clock on. */
  later(milliseconds: number): void
  now(): Date
}

export const day = 24 * 60 * 60 * 1000

const cleanups: Array<() => Promise<void>> = []

afterEach(async () => {
  for (const cleanup of cleanups.splice(0).reverse()) await cleanup()
})

export function afterwards(cleanup: () => Promise<void>): void {
  cleanups.push(cleanup)
}

export async function folder(): Promise<string> {
  const path = await mkdtemp(join(tmpdir(), 'hippotrophy-test-'))
  afterwards(() => rm(path, { recursive: true, force: true }))
  return path
}

/** The server on a port of its own, with a data folder of its own unless one is given, and a clock the test sets. */
export async function bench(change: Partial<Config> = {}, dataFolder?: string): Promise<Bench> {
  const data = dataFolder ?? (await folder())
  const clock = { now: new Date('2026-03-02T10:00:00Z') }
  const config: Config = { ...defaults(data), scrypt: quick, now: () => clock.now, log: () => undefined, ...change }
  const app = createApp(config)
  const server = createServer(app.handler)
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()))
  afterwards(
    () =>
      new Promise((resolve) => {
        server.close(() => resolve())
        server.closeAllConnections()
      }),
  )
  const host = `127.0.0.1:${(server.address() as AddressInfo).port}`
  return {
    url: `http://${host}`,
    host,
    folder: data,
    config,
    app,
    at: (moment) => {
      clock.now = new Date(moment)
    },
    later: (milliseconds) => {
      clock.now = new Date(clock.now.getTime() + milliseconds)
    },
    now: () => clock.now,
  }
}

export type Headers = Record<string, string>

export const passwordOf = (name: string): string => `the password of ${name}`

async function ensureUser(bench: Bench, name: string): Promise<void> {
  if (!(await bench.app.accounts.named(name))) await bench.app.accounts.add(name, passwordOf(name))
}

export function signIn(bench: Bench, body: unknown, headers: Headers = {}): Promise<Response> {
  return fetch(`${bench.url}/api/session`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...headers },
    body: JSON.stringify(body),
  })
}

/** Signed in as an iPhone is: the headers that carry its token. Makes the user if there is none. */
export async function device(bench: Bench, name = 'alex'): Promise<Headers> {
  await ensureUser(bench, name)
  const response = await signIn(bench, { user: name, password: passwordOf(name), bearer: true })
  expect(response.status).toBe(200)
  const { token } = (await response.json()) as { token: string }
  return { Authorization: `Bearer ${token}` }
}

/** Signed in as a browser is: the cookie, as the browser would send it back. */
export async function browser(bench: Bench, name = 'alex'): Promise<Headers> {
  await ensureUser(bench, name)
  const response = await signIn(bench, { user: name, password: passwordOf(name) })
  expect(response.status).toBe(200)
  const [cookie] = response.headers.getSetCookie()
  return { Cookie: (cookie ?? '').split(';')[0] ?? '' }
}

export function sha256(bytes: Uint8Array | string): string {
  return createHash('sha256').update(bytes).digest('hex')
}

/** A document as the server sees one: some gzipped bytes. */
export function document(text: string): Buffer {
  return gzipSync(JSON.stringify({ syncFormat: 3, note: text }))
}

/** The tag the server gives these bytes as revision `rev`, quoted as in the header. */
export function tag(rev: number, bytes: Uint8Array): string {
  return `"${rev}-${sha256(bytes).slice(0, 8)}"`
}

export async function datasetId(bench: Bench, who: Headers): Promise<string> {
  const response = await fetch(`${bench.url}/api/data`, { method: 'HEAD', headers: who })
  return response.headers.get('x-dataset-id') ?? ''
}

export interface WriteOptions {
  photos?: string[]
  format?: number
  datasetId?: string
  headers?: Headers
}

/** Writes the document, built on the tag `on` — or, with `null`, as the first there is. */
export async function write(bench: Bench, who: Headers, bytes: Uint8Array, on: string | null, options: WriteOptions = {}): Promise<Response> {
  const envelope = Buffer.from(JSON.stringify({ photos: options.photos ?? [] }) + '\n')
  return fetch(`${bench.url}/api/data`, {
    method: 'PUT',
    headers: {
      ...who,
      'X-Dataset-Id': options.datasetId ?? (await datasetId(bench, who)),
      'X-Sync-Format': String(options.format ?? 3),
      ...(on === null ? { 'If-None-Match': '*' } : { 'If-Match': on }),
      ...options.headers,
    },
    body: Buffer.concat([envelope, bytes]),
  })
}

export async function read(bench: Bench, who: Headers, headers: Headers = {}): Promise<{ response: Response; bytes: Buffer }> {
  const response = await fetch(`${bench.url}/api/data`, { headers: { ...who, ...headers } })
  return { response, bytes: Buffer.from(await response.arrayBuffer()) }
}

export interface RawAnswer {
  status: number
  headers: IncomingHttpHeaders
  body: Buffer
}

/**
 * A request exactly as written: `fetch` tidies a path with `..` in it before
 * sending, and sets the length of the body itself. `sent`, if given, is what
 * goes out of the body before the answer is waited for.
 */
export function raw(bench: Bench, method: string, path: string, headers: Headers = {}, sent?: Uint8Array): Promise<RawAnswer> {
  return new Promise((resolve, reject) => {
    const [hostname, port] = bench.host.split(':')
    const outgoing = request({ hostname, port, method, path, headers }, (incoming) => {
      const chunks: Buffer[] = []
      incoming.on('data', (chunk: Buffer) => chunks.push(chunk))
      incoming.on('end', () => {
        outgoing.destroy()
        resolve({ status: incoming.statusCode ?? 0, headers: incoming.headers, body: Buffer.concat(chunks) })
      })
    })
    outgoing.on('error', reject)
    if (sent === undefined) outgoing.end()
    else outgoing.write(sent)
  })
}
