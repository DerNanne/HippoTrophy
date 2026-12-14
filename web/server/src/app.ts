import type { FileHandle } from 'node:fs/promises'
import type { IncomingMessage, ServerResponse } from 'node:http'
import { join } from 'node:path'
import { pipeline } from 'node:stream/promises'
import { Accounts, longestName, longestPassword } from './accounts.ts'
import { Attempts } from './attempts.ts'
import type { Config } from './config.ts'
import { cookie, discardBody, header, ownTagIn, quoted, readBody, Refusal, sendJSON, sendNothing, tagsIn } from './http.ts'
import { Queues } from './queue.ts'
import { Sessions, type Session } from './sessions.ts'
import { sendStatic } from './statics.ts'
import { isDayName, isPhotoName, Store, type Meta, type Precondition } from './store.ts'

export interface App {
  accounts: Accounts
  handler: (req: IncomingMessage, res: ServerResponse) => void
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/

/**
 * The server without its socket: the web app's files, and under /api the
 * sign-in and what an account keeps here — its document, its photos, its
 * daily copies. Whose they are comes from the session alone, never from a path.
 *
 * It keeps the document without reading it. It checks which dataset a write
 * is for, which revision it builds on, that its format is not older than the
 * one kept, that it is not too large and that its photos are here.
 */
export function createApp(config: Config): App {
  const queues = new Queues()
  const accounts = new Accounts(config.dataFolder, config.scrypt, config.now)
  const store = new Store(join(config.dataFolder, 'accounts'), queues, config.now, config.keepDays, config.log, config.interrupt)
  const sessions = new Sessions((id) => store.folder(id), queues, config.now, config.lifetimes)
  const attempts = new Attempts(config.attempts.limit, config.attempts.window)
  // __Host-: a browser takes such a cookie only over HTTPS, for this host alone and for all of its paths.
  const cookieName = config.secureCookie ? '__Host-hippotrophy' : 'hippotrophy'
  /** Logins whose password is being checked or waits to be. */
  let signingIn = 0
  /** Bytes of uploads in memory, or still to come of those begun. */
  let held = 0

  function cookieWith(key: string, seconds: number): string {
    return `${cookieName}=${key}; Path=/; Max-Age=${seconds}; HttpOnly; SameSite=Strict${config.secureCookie ? '; Secure' : ''}`
  }

  function secondsUntil(moment: Date): number {
    return Math.max(0, Math.round((moment.getTime() - config.now().getTime()) / 1000))
  }

  function only(req: IncomingMessage, ...methods: string[]): void {
    if (!methods.includes(req.method ?? '')) throw new Refusal(405, 'method_not_allowed', {}, { Allow: methods.join(', ') })
  }

  /**
   * A write a browser sends says where its page is from, and that has to be
   * here. With the cookie being SameSite=Strict and every write a PUT, a
   * DELETE or a POST of JSON — none of which a page elsewhere may send
   * unasked — that is what stands in for a CSRF token. An app has no page
   * and sends no Origin; a cookie without one is refused.
   */
  function checkOrigin(req: IncomingMessage, session: Session | undefined): void {
    if (req.method === 'GET' || req.method === 'HEAD') return
    const origin = header(req, 'origin')
    if (origin === undefined) {
      if (session?.kind === 'cookie') throw new Refusal(403, 'origin')
      return
    }
    let host: string | undefined
    try {
      host = new URL(origin).host
    } catch {
      host = undefined
    }
    if (host === undefined || host !== ownHost(req)) throw new Refusal(403, 'origin')
  }

  /**
   * The name this server was asked for. A reverse proxy that does not pass
   * the Host header on says it in X-Forwarded-Host, which counts where the
   * proxy is trusted and nowhere else.
   */
  function ownHost(req: IncomingMessage): string | undefined {
    const forwarded = config.trustProxy ? header(req, 'x-forwarded-host')?.split(',').at(-1)?.trim() : undefined
    return (forwarded || header(req, 'host'))?.toLowerCase()
  }

  async function identify(req: IncomingMessage): Promise<Session | undefined> {
    const withId = (id: string) => accounts.withId(id)
    // A token where one is sent, and then nothing else. An Authorization
    // header of another kind is a proxy's in front, not a sign-in here.
    const token = /^Bearer\s+(\S+)$/i.exec(header(req, 'authorization') ?? '')?.[1]
    if (token !== undefined) return sessions.find(token, 'bearer', withId)
    const key = cookie(req, cookieName)
    return key === undefined ? undefined : sessions.find(key, 'cookie', withId)
  }

  async function signedIn(req: IncomingMessage, res: ServerResponse): Promise<Session> {
    const session = await identify(req)
    if (!session) throw new Refusal(401, 'not_signed_in', {}, { 'WWW-Authenticate': 'Bearer realm="HippoTrophy"' })
    checkOrigin(req, session)
    if (session.renewed && session.kind === 'cookie') {
      const key = cookie(req, cookieName)
      if (key !== undefined) res.setHeader('Set-Cookie', cookieWith(key, secondsUntil(session.expiresAt)))
    }
    return session
  }

  /** Where a login comes from, for counting the wrong ones. */
  function address(req: IncomingMessage): string {
    const forwarded = config.trustProxy ? header(req, 'x-forwarded-for')?.split(',').at(-1)?.trim() : undefined
    return forwarded || req.socket.remoteAddress || 'unknown'
  }

  async function signIn(req: IncomingMessage, res: ServerResponse): Promise<void> {
    checkOrigin(req, undefined)
    const type = (header(req, 'content-type') ?? '').split(';')[0]?.trim().toLowerCase()
    if (type !== 'application/json') throw new Refusal(415, 'json_only')
    let body: { user?: unknown; password?: unknown; bearer?: unknown }
    try {
      body = JSON.parse((await readBody(req, 4096, 'too_large')).toString('utf8')) as typeof body
    } catch (error) {
      if (error instanceof Refusal) throw error
      throw new Refusal(400, 'bad_request')
    }
    const { user, password } = body ?? {}
    if (typeof user !== 'string' || typeof password !== 'string' || user === '' || password === '') throw new Refusal(400, 'bad_request')
    // Longer than any name or password here can be: no login, and so not a
    // try either. Counted, such tries would cost nothing to make and could
    // push the ones that matter out of the count.
    if (user.length > longestName || password.length > longestPassword) throw new Refusal(400, 'bad_request')

    const now = config.now().getTime()
    const keys = [`address:${address(req)}`, `user:${user.toLowerCase()}`]
    const wait = attempts.blockedFor(keys, now)
    if (wait > 0) {
      const seconds = Math.ceil(wait / 1000)
      throw new Refusal(429, 'too_many_attempts', { retryAfter: seconds }, { 'Retry-After': String(seconds) })
    }
    // Every try from here on waits for its turn at the password check. With
    // no end to that line, a flood of logins would be kept, each with its
    // connection, and counted before any of them had cost anything.
    if (signingIn >= config.attempts.waiting) throw new Refusal(503, 'busy', {}, { 'Retry-After': '2' })
    attempts.begin(keys, now)
    signingIn += 1
    let account
    try {
      account = await accounts.verify(user, password)
    } finally {
      signingIn -= 1
    }
    // One answer for a wrong password and a name nobody has.
    if (!account) throw new Refusal(401, 'wrong_login')
    attempts.forgive(keys, now)

    const kind = body.bearer === true ? 'bearer' : 'cookie'
    const opened = await sessions.open(account, kind)
    const answer = { user: account.name, kind, expires: opened.expiresAt.toISOString() }
    if (kind === 'bearer') sendJSON(res, 200, { ...answer, token: opened.key })
    else sendJSON(res, 200, answer, { 'Set-Cookie': cookieWith(opened.key, secondsUntil(opened.expiresAt)) })
  }

  async function session(req: IncomingMessage, res: ServerResponse): Promise<void> {
    only(req, 'POST', 'GET', 'DELETE')
    if (req.method === 'POST') return signIn(req, res)
    const who = await signedIn(req, res)
    if (req.method === 'GET') {
      sendJSON(res, 200, { user: who.account.name, kind: who.kind, expires: who.expiresAt.toISOString() })
      return
    }
    await sessions.close(who)
    sendNothing(res, 204, who.kind === 'cookie' ? { 'Set-Cookie': cookieWith('', 0) } : {})
  }

  /** What is kept, in headers: on every answer about the document, the refusals included. */
  function state(meta: Meta): Record<string, string> {
    return {
      'X-Dataset-Id': meta.datasetId,
      ...(meta.etag === null ? {} : { ETag: quoted(meta.etag) }),
      ...(meta.syncFormat === null ? {} : { 'X-Sync-Format': String(meta.syncFormat) }),
    }
  }

  async function sendFile(res: ServerResponse, file: FileHandle, headers: Record<string, string>): Promise<void> {
    try {
      res.writeHead(200, headers)
      await pipeline(file.createReadStream({ autoClose: false }), res)
    } finally {
      await file.close()
    }
  }

  async function readData(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const who = await signedIn(req, res)
    const known = tagsIn(header(req, 'if-none-match'))
    const { meta, file } =
      req.method === 'HEAD' ? { meta: await store.meta(who.account.id), file: undefined } : await store.document(who.account.id, known)
    if (meta.etag === null) return sendNothing(res, 204, state(meta))
    if (known.includes(meta.etag)) return sendNothing(res, 304, state(meta))
    const headers = { ...state(meta), 'Content-Type': 'application/gzip', 'Content-Length': String(meta.size) }
    if (!file) return sendNothing(res, 200, headers)
    await sendFile(res, file, headers)
  }

  /** What a write says it builds on: one revision, or that there is none yet. */
  function preconditionOf(req: IncomingMessage): Precondition {
    const ifMatch = header(req, 'if-match')
    const ifNoneMatch = header(req, 'if-none-match')
    if (ifMatch === undefined && ifNoneMatch === undefined) throw new Refusal(428, 'precondition_required')
    if (ifMatch !== undefined && ifNoneMatch === undefined) {
      const tag = ownTagIn(ifMatch)
      if (tag !== undefined) return { ifMatch: tag }
    }
    if (ifMatch === undefined && ifNoneMatch?.trim() === '*') return { ifNoneMatch: '*' }
    throw new Refusal(400, 'bad_precondition')
  }

  /**
   * Makes room in memory for an upload of up to `limit` bytes, or says to
   * come back: an upload is held whole until it is on the disk, and without
   * a bound a handful of slow ones would take all the memory there is. One
   * upload alone always has room. Returns what gives the room back.
   */
  function hold(req: IncomingMessage, limit: number): () => void {
    const declared = Number(header(req, 'content-length'))
    const bytes = Number.isFinite(declared) && declared >= 0 ? Math.min(declared, limit) : limit
    if (held > 0 && held + bytes > config.uploadsHeld) throw new Refusal(503, 'busy', {}, { 'Retry-After': '2' })
    held += bytes
    let given = false
    return () => {
      if (!given) held -= bytes
      given = true
    }
  }

  /** The first line of a write: the photos the document names. The server reads this line and nothing after it. */
  function photosIn(line: Buffer): string[] {
    let envelope: unknown
    try {
      envelope = JSON.parse(line.toString('utf8'))
    } catch {
      throw new Refusal(400, 'bad_envelope')
    }
    const photos = typeof envelope === 'object' && envelope !== null ? (envelope as { photos?: unknown }).photos : undefined
    if (!Array.isArray(photos) || !photos.every((photo): photo is string => typeof photo === 'string' && isPhotoName(photo))) {
      throw new Refusal(400, 'bad_envelope')
    }
    return photos
  }

  async function writeData(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const who = await signedIn(req, res)
    const format = header(req, 'x-sync-format') ?? ''
    if (!/^[1-9]\d{0,8}$/.test(format)) throw new Refusal(400, 'bad_sync_format')
    // In small letters, as the server hands it out. A client that keeps it as a UUID may well send capitals.
    const datasetId = (header(req, 'x-dataset-id') ?? '').toLowerCase()
    if (!uuid.test(datasetId)) throw new Refusal(400, 'bad_dataset_id')
    const precondition = preconditionOf(req)

    const { limits } = config
    const release = hold(req, limits.envelope + 1 + limits.data)
    try {
      await takeData(req, res, who, { datasetId, syncFormat: Number(format), precondition })
    } finally {
      release()
    }
  }

  async function takeData(
    req: IncomingMessage,
    res: ServerResponse,
    who: Session,
    write: { datasetId: string; syncFormat: number; precondition: Precondition },
  ): Promise<void> {
    const { limits } = config
    const body = await readBody(req, limits.envelope + 1 + limits.data, 'data_too_large')
    const end = body.indexOf(0x0a)
    if (end < 0 || end > limits.envelope) {
      throw body.length > limits.envelope ? new Refusal(413, 'envelope_too_large', { limit: limits.envelope }) : new Refusal(400, 'bad_envelope')
    }
    const photos = photosIn(body.subarray(0, end))
    const document = body.subarray(end + 1)
    if (document.length > limits.data) throw new Refusal(413, 'data_too_large', { limit: limits.data })
    // Gzip by its first two bytes. What is inside is the apps' to read.
    if (document[0] !== 0x1f || document[1] !== 0x8b) throw new Refusal(400, 'not_gzip')

    const outcome = await store.write(who.account.id, { ...write, photos, document })
    const { meta } = outcome
    switch (outcome.kind) {
      case 'stored':
        return sendJSON(res, outcome.first ? 201 : 200, { rev: meta.rev, etag: meta.etag }, state(meta))
      case 'datasetChanged':
        throw new Refusal(409, 'dataset_changed', { datasetId: meta.datasetId }, state(meta))
      case 'formatTooOld':
        throw new Refusal(409, 'format_too_old', { syncFormat: meta.syncFormat }, state(meta))
      case 'preconditionFailed':
        throw new Refusal(412, 'precondition_failed', { etag: meta.etag }, state(meta))
      case 'photosMissing':
        throw new Refusal(422, 'photos_missing', { missing: outcome.missing }, state(meta))
    }
  }

  async function photo(req: IncomingMessage, res: ServerResponse, name: string): Promise<void> {
    if (!isPhotoName(name)) throw new Refusal(404, 'not_found')
    only(req, 'GET', 'HEAD', 'PUT')
    const who = await signedIn(req, res)
    if (req.method === 'PUT') {
      const release = hold(req, config.limits.photo)
      try {
        const bytes = await readBody(req, config.limits.photo, 'photo_too_large')
        const outcome = await store.addPhoto(who.account.id, name, bytes)
        if (outcome === 'mismatch') throw new Refusal(422, 'hash_mismatch')
        return sendNothing(res, outcome === 'created' ? 201 : 204)
      } finally {
        release()
      }
    }
    const found = await store.photo(who.account.id, name)
    if (!found) throw new Refusal(404, 'not_found')
    const headers = { 'Content-Type': 'image/jpeg', 'Content-Length': String(found.size), ETag: quoted(name) }
    if (req.method === 'HEAD') {
      await found.file.close()
      return sendNothing(res, 200, headers)
    }
    await sendFile(res, found.file, headers)
  }

  async function history(req: IncomingMessage, res: ServerResponse, day: string | undefined): Promise<void> {
    if (day !== undefined && !isDayName(day)) throw new Refusal(404, 'not_found')
    only(req, 'GET', 'HEAD')
    const who = await signedIn(req, res)
    if (day === undefined) {
      const days = (await store.history(who.account.id)).map(({ photoHashes: _, ...kept }) => kept)
      return sendJSON(res, 200, { days })
    }
    const found = await store.day(who.account.id, day)
    if (!found) throw new Refusal(404, 'not_found')
    const headers = {
      'Content-Type': 'application/gzip',
      'Content-Length': String(found.entry.size),
      ETag: quoted(found.entry.etag),
      'X-Sync-Format': String(found.entry.syncFormat),
    }
    if (req.method === 'HEAD') {
      await found.file.close()
      return sendNothing(res, 200, headers)
    }
    await sendFile(res, found.file, headers)
  }

  async function api(req: IncomingMessage, res: ServerResponse, path: string): Promise<void> {
    res.setHeader('Cache-Control', 'no-store')
    if (path === '/api/version') {
      only(req, 'GET', 'HEAD')
      return sendJSON(res, 200, {
        name: 'HippoTrophy',
        api: 1,
        version: config.version,
        commit: config.commit ?? null,
        syncFormat: config.webFormats ?? null,
        limits: config.limits,
        time: config.now().toISOString(),
      })
    }
    if (path === '/api/session') return session(req, res)
    if (path === '/api/data') {
      only(req, 'GET', 'HEAD', 'PUT')
      return req.method === 'PUT' ? writeData(req, res) : readData(req, res)
    }
    if (path === '/api/photos') {
      only(req, 'GET', 'HEAD')
      const who = await signedIn(req, res)
      return sendJSON(res, 200, { photos: await store.photos(who.account.id) })
    }
    if (path.startsWith('/api/photos/')) return photo(req, res, path.slice('/api/photos/'.length))
    if (path === '/api/history') return history(req, res, undefined)
    if (path.startsWith('/api/history/')) return history(req, res, path.slice('/api/history/'.length))
    throw new Refusal(404, 'not_found')
  }

  async function handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const started = performance.now()
    const path = (req.url ?? '').split('?')[0] ?? ''
    const underAPI = path === '/api' || path.startsWith('/api/')
    res.setHeader('X-Content-Type-Options', 'nosniff')
    try {
      if (!path.startsWith('/')) throw new Refusal(400, 'bad_path')
      if (underAPI) await api(req, res, path)
      else await sendStatic(req, res, config.publicFolder, path)
    } catch (error) {
      if (res.headersSent) {
        // Cut off in the middle of an answer. A client that went away, before or while it was sent, is nothing to write down.
        const code = (error as { code?: unknown }).code
        if (code !== 'ERR_STREAM_PREMATURE_CLOSE' && code !== 'ERR_STREAM_UNABLE_TO_PIPE') config.log(`${req.method} ${path} broke off: ${String(error)}`)
        res.destroy()
      } else if (error instanceof Refusal) {
        discardBody(req, res)
        sendJSON(res, error.status, { error: error.reason, ...error.details }, error.headers)
      } else {
        config.log(`${req.method} ${path} failed: ${error instanceof Error ? (error.stack ?? error.message) : String(error)}`)
        discardBody(req, res)
        sendJSON(res, 500, { error: 'internal' })
      }
    }
    if (underAPI) config.log(`${address(req)} ${req.method} ${path} ${res.statusCode} ${Math.round(performance.now() - started)} ms`)
  }

  return { accounts, handler: (req, res) => void handle(req, res) }
}
