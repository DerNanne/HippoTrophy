import { mkdir, open, readFile, rename } from 'node:fs/promises'
import { dirname } from 'node:path'

/** What only the server's own user may read: accounts, sessions, a user's training. */
const privateFile = 0o600
const privateFolder = 0o700

export function isMissing(error: unknown): boolean {
  return typeof error === 'object' && error !== null && (error as { code?: unknown }).code === 'ENOENT'
}

export async function makeFolder(path: string): Promise<void> {
  await mkdir(path, { recursive: true, mode: privateFolder })
}

/**
 * Writes a file whole: beside it first, synced, then moved over it. A reader
 * sees the old file or the new one, and so does whoever starts after a crash.
 * What is left beside it after a crash is written over by the next write.
 *
 * Two writers of one file have to take turns. Inside an account's folder the
 * account's queue sees to that.
 */
export async function writeWhole(path: string, data: string | Uint8Array): Promise<void> {
  const beside = `${path}.tmp`
  const handle = await open(beside, 'w', privateFile)
  try {
    await handle.writeFile(data)
    await handle.sync()
  } finally {
    await handle.close()
  }
  await rename(beside, path)
  await syncFolder(dirname(path))
}

/** So that the new name survives a power cut too. Not every file system syncs a folder; the move stands either way. */
async function syncFolder(path: string): Promise<void> {
  try {
    const handle = await open(path, 'r')
    try {
      await handle.sync()
    } finally {
      await handle.close()
    }
  } catch {
    // Nothing to do about it, and nothing lost that a sync would have saved.
  }
}

/** The file's JSON, or nothing if there is no such file. One that is there and not JSON is an error, not an empty one. */
export async function readJSON(path: string): Promise<unknown> {
  let text: string
  try {
    text = await readFile(path, 'utf8')
  } catch (error) {
    if (isMissing(error)) return undefined
    throw error
  }
  try {
    return JSON.parse(text)
  } catch {
    throw new Error(`${path} is not JSON.`)
  }
}
