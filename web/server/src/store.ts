import { createHash, randomUUID } from 'node:crypto'
import { open, readdir, readFile, stat, unlink, type FileHandle } from 'node:fs/promises'
import { join } from 'node:path'
import { isMissing, makeFolder, readJSON, writeWhole } from './files.ts'
import type { Queues } from './queue.ts'

/**
 * What the server knows about an account's data: which bytes are the
 * document, which revision they are, and what they were said to be. It never
 * opens the document itself.
 */
export interface Meta {
  version: 1
  /** Rolled once, when the account's data begins. A restored or replaced volume has another. */
  datasetId: string
  rev: number
  /** `<rev>-<first 8 hex of the bytes' SHA-256>`, without the quotes of the header. Nothing before the first write. */
  etag: string | null
  syncFormat: number | null
  updatedAt: string | null
  /** The file in revisions/ that is the document. */
  currentFile: string | null
  size: number | null
  /** The photos the document names, as its writer listed them. */
  photoHashes: string[]
}

export type Precondition = { ifMatch: string } | { ifNoneMatch: '*' }

export interface Write {
  datasetId: string
  syncFormat: number
  precondition: Precondition
  photos: string[]
  document: Uint8Array
}

export type Refused = 'datasetChanged' | 'formatTooOld' | 'preconditionFailed'

export type WriteOutcome =
  | { kind: 'stored'; first: boolean; meta: Meta }
  | { kind: Refused; meta: Meta }
  | { kind: 'photosMissing'; missing: string[]; meta: Meta }

export interface Day {
  /** The UTC day the state was last written on. */
  day: string
  rev: number
  etag: string
  syncFormat: number
  updatedAt: string
  size: number
  photoHashes: string[]
}

/** Where a write can be cut off, for the tests that cut it off there. */
export type Step = 'revision' | 'day' | 'switch'

const photoName = /^[0-9a-f]{64}$/
const dayName = /^\d{4}-\d{2}-\d{2}$/

export function isPhotoName(name: string): boolean {
  return photoName.test(name)
}

export function isDayName(name: string): boolean {
  return dayName.test(name)
}

/**
 * What stands in the way of a write, by what the server holds. Another
 * dataset first: nothing else compares across two of them. Then the format,
 * which no later try gets around, before the revision, which the next try does.
 */
export function refusal(meta: Meta, write: Pick<Write, 'datasetId' | 'syncFormat' | 'precondition'>): Refused | undefined {
  if (write.datasetId !== meta.datasetId) return 'datasetChanged'
  if (meta.syncFormat !== null && write.syncFormat < meta.syncFormat) return 'formatTooOld'
  const builtOn = 'ifMatch' in write.precondition ? write.precondition.ifMatch : null
  if (builtOn !== meta.etag) return 'preconditionFailed'
  return undefined
}

export function utcDay(moment: Date | string): string {
  return new Date(moment).toISOString().slice(0, 10)
}

/** The days to let go so that the newest `keep` stay. */
export function daysToDrop(days: string[], keep: number): string[] {
  const oldestFirst = [...days].sort()
  return oldestFirst.slice(0, Math.max(0, oldestFirst.length - keep))
}

export function sha256(bytes: Uint8Array): string {
  return createHash('sha256').update(bytes).digest('hex')
}

/**
 * The documents, photos and daily copies of all accounts, each account in
 * its own folder:
 *
 *   meta.json                  what is current (see Meta)
 *   revisions/8-d40e81b0.json.gz   the current document, never changed once written
 *   photos/<sha256>            never changed, never deleted by a client
 *   history/2026-12-13.json.gz the last state of a day, with 2026-12-13.meta.json beside it
 *
 * A write puts the new bytes down first and then moves meta.json over to
 * them. Whoever reads, or starts after a crash, finds meta.json naming one
 * whole file: the one before or the one after.
 */
export class Store {
  private readonly root: string
  private readonly queues: Queues
  private readonly now: () => Date
  private readonly keepDays: number
  private readonly log: (line: string) => void
  private readonly interrupt: ((step: Step) => void) | undefined

  constructor(root: string, queues: Queues, now: () => Date, keepDays: number, log: (line: string) => void, interrupt?: (step: Step) => void) {
    this.root = root
    this.queues = queues
    this.now = now
    this.keepDays = keepDays
    this.log = log
    this.interrupt = interrupt
  }

  folder(accountId: string): string {
    return join(this.root, accountId)
  }

  meta(accountId: string): Promise<Meta> {
    return this.queues.run(accountId, () => this.load(accountId))
  }

  /**
   * What is current and, unless the asker has it already, the document
   * opened for reading. Both in one turn of the queue: the file named is there.
   */
  document(accountId: string, known: string[] = []): Promise<{ meta: Meta; file?: FileHandle }> {
    return this.queues.run(accountId, async () => {
      const meta = await this.load(accountId)
      if (meta.currentFile === null || meta.etag === null || known.includes(meta.etag)) return { meta }
      return { meta, file: await open(join(this.folder(accountId), 'revisions', meta.currentFile), 'r') }
    })
  }

  write(accountId: string, write: Write): Promise<WriteOutcome> {
    return this.queues.run(accountId, async () => {
      const folder = this.folder(accountId)
      const meta = await this.load(accountId)
      const refused = refusal(meta, write)
      if (refused) return { kind: refused, meta }

      const photos = [...new Set(write.photos)].sort()
      const there = new Set(await this.photoNames(folder))
      const missing = photos.filter((photo) => !there.has(photo))
      if (missing.length > 0) return { kind: 'photosMissing', missing, meta }

      const now = this.now()
      const rev = meta.rev + 1
      const etag = `${rev}-${sha256(write.document).slice(0, 8)}`
      const file = `${etag}.json.gz`
      await makeFolder(join(folder, 'revisions'))
      await writeWhole(join(folder, 'revisions', file), write.document)
      this.interrupt?.('revision')

      // The last state of a day stays: before the first write of a later day
      // takes its place, it goes to history/ under the day it is from.
      if (meta.currentFile !== null && meta.updatedAt !== null && utcDay(now) > utcDay(meta.updatedAt)) {
        await this.keep(folder, meta)
        this.interrupt?.('day')
      }

      const next: Meta = {
        version: 1,
        datasetId: meta.datasetId,
        rev,
        etag,
        syncFormat: write.syncFormat,
        updatedAt: now.toISOString(),
        currentFile: file,
        size: write.document.byteLength,
        photoHashes: photos,
      }
      await writeWhole(join(folder, 'meta.json'), JSON.stringify(next))
      this.interrupt?.('switch')

      // The write stands. Clearing up after it must not make a failure of it.
      await this.tidy(folder, next).catch((error: unknown) => this.log(`Could not clear up in ${folder}: ${String(error)}`))
      return { kind: 'stored', first: meta.currentFile === null, meta: next }
    })
  }

  async photos(accountId: string): Promise<string[]> {
    return (await this.photoNames(this.folder(accountId))).sort()
  }

  /** The photo opened for reading, or nothing. Needs no turn in the queue: a photo is whole or not there. */
  async photo(accountId: string, name: string): Promise<{ file: FileHandle; size: number } | undefined> {
    try {
      const file = await open(join(this.folder(accountId), 'photos', name), 'r')
      return { file, size: (await file.stat()).size }
    } catch (error) {
      if (isMissing(error)) return undefined
      throw error
    }
  }

  /** Takes a photo under the name its bytes give it. One that is there stays as it is. */
  addPhoto(accountId: string, name: string, bytes: Uint8Array): Promise<'created' | 'there' | 'mismatch'> {
    if (sha256(bytes) !== name) return Promise.resolve('mismatch')
    return this.queues.run(accountId, async () => {
      const folder = join(this.folder(accountId), 'photos')
      const path = join(folder, name)
      try {
        await stat(path)
        return 'there'
      } catch (error) {
        if (!isMissing(error)) throw error
      }
      await makeFolder(folder)
      await writeWhole(path, bytes)
      return 'created'
    })
  }

  /** The days kept, newest first. */
  async history(accountId: string): Promise<Day[]> {
    const folder = join(this.folder(accountId), 'history')
    const days: Day[] = []
    for (const day of await this.dayNames(folder)) {
      const entry = await this.dayEntry(folder, day)
      if (entry) days.push(entry)
    }
    return days.sort((one, other) => (one.day < other.day ? 1 : -1))
  }

  async day(accountId: string, day: string): Promise<{ entry: Day; file: FileHandle } | undefined> {
    const folder = join(this.folder(accountId), 'history')
    const entry = await this.dayEntry(folder, day)
    if (!entry) return undefined
    try {
      return { entry, file: await open(join(folder, `${day}.json.gz`), 'r') }
    } catch (error) {
      if (isMissing(error)) return undefined
      throw error
    }
  }

  private async load(accountId: string): Promise<Meta> {
    const folder = this.folder(accountId)
    const found = await readJSON(join(folder, 'meta.json'))
    if (found !== undefined) {
      const meta = found as Meta
      if (meta.version !== 1) throw new Error(`${join(folder, 'meta.json')} was written by a newer HippoTrophy server.`)
      return meta
    }
    // No meta.json is an account that has nothing yet. With a document lying
    // there it is a damaged folder: beginning anew would hand out a new
    // dataset id and clear the document away with the first write.
    if ((await names(join(folder, 'revisions'))).length > 0) {
      throw new Error(`${folder} holds a document but no meta.json.`)
    }
    const meta: Meta = {
      version: 1,
      datasetId: randomUUID(),
      rev: 0,
      etag: null,
      syncFormat: null,
      updatedAt: null,
      currentFile: null,
      size: null,
      photoHashes: [],
    }
    await makeFolder(folder)
    await writeWhole(join(folder, 'meta.json'), JSON.stringify(meta))
    return meta
  }

  /** Copies what is current to history/, the document first: a day counts once its meta file is there. */
  private async keep(folder: string, meta: Meta): Promise<void> {
    if (meta.currentFile === null || meta.etag === null || meta.syncFormat === null || meta.updatedAt === null || meta.size === null) return
    const history = join(folder, 'history')
    const day = utcDay(meta.updatedAt)
    await makeFolder(history)
    // A day that is kept stays as it is. With the clock set back, a later state would claim the same day.
    if ((await this.dayEntry(history, day)) !== undefined) return
    await writeWhole(join(history, `${day}.json.gz`), await readFile(join(folder, 'revisions', meta.currentFile)))
    const entry: Day = {
      day,
      rev: meta.rev,
      etag: meta.etag,
      syncFormat: meta.syncFormat,
      updatedAt: meta.updatedAt,
      size: meta.size,
      photoHashes: meta.photoHashes,
    }
    await writeWhole(join(history, `${day}.meta.json`), JSON.stringify(entry))
  }

  /**
   * Clears away what the switch left behind: the revisions before the
   * current one, what is no revision at all, and the days beyond those kept.
   * The write stands without it, so a file that will not go is tried again
   * after the next write.
   *
   * A revision with the current number and other bytes stays until the next
   * write. There is none while one server has the folder — but should two
   * ever write side by side, neither clears away the file the other's
   * meta.json may name.
   */
  private async tidy(folder: string, meta: Meta): Promise<void> {
    const revisions = join(folder, 'revisions')
    for (const name of await names(revisions)) {
      if (isBefore(name, meta.rev)) await unlink(join(revisions, name)).catch(() => undefined)
    }
    const history = join(folder, 'history')
    for (const day of daysToDrop(await this.dayNames(history), this.keepDays)) {
      await unlink(join(history, `${day}.meta.json`)).catch(() => undefined)
      await unlink(join(history, `${day}.json.gz`)).catch(() => undefined)
    }
  }

  private async photoNames(folder: string): Promise<string[]> {
    return (await names(join(folder, 'photos'))).filter(isPhotoName)
  }

  private async dayNames(history: string): Promise<string[]> {
    return (await names(history))
      .filter((name) => name.endsWith('.meta.json'))
      .map((name) => name.slice(0, -'.meta.json'.length))
      .filter(isDayName)
  }

  private async dayEntry(history: string, day: string): Promise<Day | undefined> {
    return (await readJSON(join(history, `${day}.meta.json`))) as Day | undefined
  }
}

const revisionFile = /^(\d+)-[0-9a-f]{8}\.json\.gz$/

/** A revision from before `rev`, or no revision at all: what a write that was cut off left beside one. */
export function isBefore(name: string, rev: number): boolean {
  const found = revisionFile.exec(name)
  return found === null || Number(found[1]) < rev
}

async function names(folder: string): Promise<string[]> {
  try {
    return await readdir(folder)
  } catch (error) {
    if (isMissing(error)) return []
    throw error
  }
}
