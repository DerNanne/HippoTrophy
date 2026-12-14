import { randomUUID } from 'node:crypto'
import { open, readFile, rename, unlink } from 'node:fs/promises'
import { join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'
import { isMissing } from './files.ts'

/** Another server is running on the folder. */
export class FolderInUse extends Error {}

export interface LockTimes {
  /** How often the one holding the lock says it is still there. */
  beat: number
  /** How long a lock nobody refreshes is waited on before it is taken over. */
  stale: number
  /** How often the one waiting looks. */
  poll: number
}

export const lockTimes: LockTimes = { beat: 10_000, stale: 30_000, poll: 1_000 }

export interface LockWatcher {
  /** Another server took the folder over all the same. This one has to stop writing. */
  onLost: () => void
  /** There is a mark, and it is being watched before anything else happens. */
  onWaiting?: () => void
  /** For tests only: called when the new mark lies ready beside a stale one, before it is moved over it. */
  beforeTakeover?: () => Promise<void>
}

interface Mark {
  id: string
  beat: number
}

/**
 * One server for one data folder. Two of them would each keep their own
 * queue and count revisions past each other, so the second one to start
 * stops instead.
 *
 * The one running writes its mark to `.lock` and writes it again every ten
 * seconds. Whoever starts and finds a mark watches it for up to thirty: a
 * mark that changes belongs to a running server; one that does not was left
 * by a crash and is taken over. A server stopped in good order takes its
 * mark with it, and the next one starts at once.
 */
export class FolderLock {
  private readonly path: string
  private readonly id: string
  private readonly times: LockTimes
  private readonly onLost: () => void
  private readonly onWaiting: () => void
  private readonly beforeTakeover: () => Promise<void>
  private beat = 0
  private timer: NodeJS.Timeout | undefined
  private beating: Promise<void> = Promise.resolve()
  private released = false

  private constructor(path: string, id: string, times: LockTimes, watcher: LockWatcher) {
    this.path = path
    this.id = id
    this.times = times
    this.onLost = watcher.onLost
    this.onWaiting = watcher.onWaiting ?? (() => undefined)
    this.beforeTakeover = watcher.beforeTakeover ?? (() => Promise.resolve())
  }

  static async take(folder: string, watcher: LockWatcher, times: LockTimes = lockTimes): Promise<FolderLock> {
    const lock = new FolderLock(join(folder, '.lock'), randomUUID(), times, watcher)
    await lock.acquire()
    lock.timer = setInterval(() => {
      lock.beating = lock.beating.then(() => lock.refresh())
    }, times.beat)
    lock.timer.unref()
    return lock
  }

  async release(): Promise<void> {
    if (this.released) return
    this.released = true
    clearInterval(this.timer)
    await this.beating
    if ((await this.holder()) === this.id) await unlink(this.path).catch(() => undefined)
  }

  private async acquire(): Promise<void> {
    if (await this.create()) return
    const found = await this.read()
    this.onWaiting()
    const waited = performance.now()
    while (performance.now() - waited < this.times.stale) {
      await sleep(this.times.poll)
      const now = await this.read()
      // Gone: the other one stopped. Whoever makes the new mark first has the folder.
      if (now === undefined) {
        if (await this.create()) return
        throw new FolderInUse('Another HippoTrophy server has just started on this data folder.')
      }
      if (now !== found) throw new FolderInUse('Another HippoTrophy server is running on this data folder.')
    }
    await this.takeOver(found)
    // Two that waited side by side both get here. The later mark stands; the other one sees that it is not its own.
    await sleep(this.times.poll)
    if ((await this.holder()) !== this.id) throw new FolderInUse('Another HippoTrophy server has taken this data folder.')
  }

  /**
   * Puts the own mark in the place of the stale one. Writing it to the disk
   * can take a while, and in that while another one may have taken the
   * folder and found it to be theirs. So the mark is written beside first,
   * and moved over only if the stale one is still what lies there.
   */
  private async takeOver(stale: string | undefined): Promise<void> {
    const beside = await this.writeBeside()
    await this.beforeTakeover()
    if ((await this.read()) !== stale) {
      await unlink(beside).catch(() => undefined)
      throw new FolderInUse('Another HippoTrophy server has taken this data folder.')
    }
    await rename(beside, this.path)
  }

  private async refresh(): Promise<void> {
    if (this.released) return
    try {
      if ((await this.holder()) !== this.id) {
        this.released = true
        clearInterval(this.timer)
        this.onLost()
        return
      }
      this.beat += 1
      await this.write()
    } catch {
      // A beat that could not be written is made up for by the next one.
    }
  }

  /** Makes the mark if there is none. False: there is one. */
  private async create(): Promise<boolean> {
    let handle
    try {
      handle = await open(this.path, 'wx', 0o600)
    } catch (error) {
      if (typeof error === 'object' && error !== null && (error as { code?: unknown }).code === 'EEXIST') return false
      throw error
    }
    try {
      await handle.writeFile(this.mark())
    } finally {
      await handle.close()
    }
    return true
  }

  /**
   * Whole, like every file here, but beside the mark under a name of its
   * own: two servers taking over the same stale mark must not write through
   * each other's file.
   */
  private async write(): Promise<void> {
    await rename(await this.writeBeside(), this.path)
  }

  private async writeBeside(): Promise<string> {
    const beside = `${this.path}.${this.id}.tmp`
    const handle = await open(beside, 'w', 0o600)
    try {
      await handle.writeFile(this.mark())
      await handle.sync()
    } finally {
      await handle.close()
    }
    return beside
  }

  private mark(): string {
    const mark: Mark = { id: this.id, beat: this.beat }
    return JSON.stringify(mark)
  }

  private async read(): Promise<string | undefined> {
    try {
      return await readFile(this.path, 'utf8')
    } catch (error) {
      if (isMissing(error)) return undefined
      throw error
    }
  }

  private async holder(): Promise<string | undefined> {
    const text = await this.read()
    if (text === undefined) return undefined
    try {
      return (JSON.parse(text) as Mark).id
    } catch {
      return undefined
    }
  }
}
