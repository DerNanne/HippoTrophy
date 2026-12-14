import { createHash, randomBytes, timingSafeEqual } from 'node:crypto'
import { join } from 'node:path'
import type { Account } from './accounts.ts'
import { makeFolder, readJSON, writeWhole } from './files.ts'
import type { Queues } from './queue.ts'

/** A browser's cookie, or the token an iPhone or iPad keeps in its keychain. */
export type SessionKind = 'cookie' | 'bearer'

interface Stored {
  /** SHA-256 of the secret. The secret itself is only ever with the one who signed in. */
  hash: string
  kind: SessionKind
  /** The account's `credentials` when it signed in. */
  credentials: number
  createdAt: string
  expiresAt: string
}

interface SessionsFile {
  version: 1
  sessions: Stored[]
}

export interface Session {
  account: Account
  kind: SessionKind
  expiresAt: Date
  /** Which of the account's sessions this is. */
  hash: string
  /** Its time was just extended: a browser needs the cookie again, with the later end. */
  renewed: boolean
}

export interface Lifetimes {
  cookie: number
  bearer: number
  /** A session in use is extended, but written down only this often. */
  renewAfter: number
}

const day = 24 * 60 * 60 * 1000
export const lifetimes: Lifetimes = { cookie: 30 * day, bearer: 365 * day, renewAfter: day }

/** More sign-ins than this and the ones ending soonest go, to make room for a new one. */
const most = 100

const accountId = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/
const secret = /^[A-Za-z0-9_-]{43}$/

function hashOf(key: string): string {
  return createHash('sha256').update(key).digest('hex')
}

/**
 * Who is signed in, in sessions.json of each account. A session's key is the
 * account's id, a dot and 32 random bytes; the id says which file to look
 * in, the bytes are the secret, and the file holds only their hash.
 */
export class Sessions {
  private readonly folder: (accountId: string) => string
  private readonly queues: Queues
  private readonly now: () => Date
  private readonly lifetimes: Lifetimes

  constructor(folder: (accountId: string) => string, queues: Queues, now: () => Date, lifetimes: Lifetimes) {
    this.folder = folder
    this.queues = queues
    this.now = now
    this.lifetimes = lifetimes
  }

  async open(account: Account, kind: SessionKind): Promise<{ key: string; expiresAt: Date }> {
    const key = randomBytes(32).toString('base64url')
    const now = this.now()
    const expiresAt = new Date(now.getTime() + this.lifetimes[kind])
    await this.change(account, (sessions) => [
      // Room is made among those there, never at the cost of the one just signing in.
      ...[...sessions].sort((one, other) => (one.expiresAt < other.expiresAt ? -1 : 1)).slice(-(most - 1)),
      { hash: hashOf(key), kind, credentials: account.credentials, createdAt: now.toISOString(), expiresAt: expiresAt.toISOString() },
    ])
    return { key: `${account.id}.${key}`, expiresAt }
  }

  /**
   * The session a key stands for, if it is one of `kind` that still holds:
   * the account is there, its password is the one signed in with, and the
   * time is not up. `accountWithId` reads the accounts as they are now.
   */
  async find(key: string, kind: SessionKind, accountWithId: (id: string) => Promise<Account | undefined>): Promise<Session | undefined> {
    const dot = key.indexOf('.')
    const id = key.slice(0, dot)
    const rest = key.slice(dot + 1)
    // The id becomes part of a path. Nothing but an id gets that far.
    if (dot < 0 || !accountId.test(id) || !secret.test(rest)) return undefined
    const account = await accountWithId(id)
    if (!account) return undefined

    const hash = hashOf(rest)
    const wanted = Buffer.from(hash, 'hex')
    const holds = (stored: Stored): boolean =>
      stored.kind === kind &&
      stored.credentials === account.credentials &&
      new Date(stored.expiresAt).getTime() > this.now().getTime() &&
      timingSafeEqual(Buffer.from(stored.hash, 'hex'), wanted)

    const found = (await this.read(account.id)).find(holds)
    if (!found) return undefined

    const now = this.now().getTime()
    const fullTime = this.lifetimes[kind]
    const due = new Date(found.expiresAt).getTime() - now < fullTime - this.lifetimes.renewAfter
    if (!due) return { account, kind, expiresAt: new Date(found.expiresAt), hash, renewed: false }

    const expiresAt = new Date(now + fullTime)
    let still = false
    try {
      await this.change(account, (sessions) =>
        sessions.map((stored) => {
          if (!holds(stored)) return stored
          still = true
          return { ...stored, expiresAt: expiresAt.toISOString() }
        }),
      )
    } catch {
      // The later end could not be written down: a full volume, say. The
      // session holds as it is, so that what is kept here can still be read.
      return { account, kind, expiresAt: new Date(found.expiresAt), hash, renewed: false }
    }
    // Signed out between the look and the write: then it is signed out.
    if (!still) return undefined
    return { account, kind, expiresAt, hash, renewed: true }
  }

  async close(session: Session): Promise<void> {
    await this.change(session.account, (sessions) => sessions.filter((stored) => stored.hash !== session.hash))
  }

  private async read(id: string): Promise<Stored[]> {
    const found = await readJSON(join(this.folder(id), 'sessions.json'))
    if (found === undefined) return []
    const file = found as SessionsFile
    if (file.version !== 1) throw new Error(`sessions.json of ${id} was written by a newer HippoTrophy server.`)
    return file.sessions
  }

  /**
   * Every change also lets go of what no longer holds: sessions past their
   * time or from an earlier password. Earlier than `account` knows of, that
   * is: a login that began before a new password was set arrives here with
   * the account as it was, and must leave those signed in since alone.
   */
  private change(account: Account, change: (sessions: Stored[]) => Stored[]): Promise<void> {
    return this.queues.run(account.id, async () => {
      const now = this.now().getTime()
      const holding = (await this.read(account.id)).filter(
        (stored) => stored.credentials >= account.credentials && new Date(stored.expiresAt).getTime() > now,
      )
      const file: SessionsFile = { version: 1, sessions: change(holding) }
      await makeFolder(this.folder(account.id))
      await writeWhole(join(this.folder(account.id), 'sessions.json'), JSON.stringify(file))
    })
  }
}
