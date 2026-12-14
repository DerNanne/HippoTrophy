import { inboxFile, type SyncOperation } from './sync'
import { readInboxFile, type File } from './inbox'

/**
 * The inbox on the server, `HippoTrophy/inbox/` beside the backup: what the web app
 * left for the iPhone, and in `conflicts/` what the iPhone could not apply.
 * Reading and writing it with the login the browser keeps for this page.
 */

/** On this page's server — see `load.ts` for why not a relative path. */
function here(path: string): URL {
  return new URL(path, location.origin)
}

export function folderOf(user: string): string {
  return `/dav/${encodeURIComponent(user)}/HippoTrophy/`
}

export class DavError extends Error {}

/** The files in a folder from a PROPFIND answer: their names, without the folder and the folders in it. */
export function filesInMultistatus(xml: string): string[] {
  const names: string[] = []
  for (const [, body] of xml.matchAll(/<(?:[\w.-]+:)?response\b[^>]*>([\s\S]*?)<\/(?:[\w.-]+:)?response>/g)) {
    if (/<(?:[\w.-]+:)?collection\s*\/>/.test(body!)) continue
    const href = body!.match(/<(?:[\w.-]+:)?href>([^<]*)<\/(?:[\w.-]+:)?href>/)?.[1]
    if (!href) continue
    const name = decodeURIComponent(href.replace(/&amp;/g, '&').split('/').filter(Boolean).at(-1) ?? '')
    if (name) names.push(name)
  }
  return names
}

/** The names the app takes from the inbox (`SyncLayout.isInboxName`). */
export function isInboxName(name: string): boolean {
  return name.endsWith('.json') && !name.startsWith('.')
}

async function list(path: string): Promise<string[]> {
  return (await files(path)).filter(isInboxName)
}

/** The files in a folder on the server; none when there is no such folder. */
export async function files(path: string): Promise<string[]> {
  const response = await fetch(here(path), { method: 'PROPFIND', headers: { Depth: '1' }, cache: 'no-store' })
  if (response.status === 404) return []
  if (!response.ok) throw new DavError(`The server answered with error ${response.status}.`)
  return filesInMultistatus(await response.text())
}

/** The day's copies the app keeps in `history/`, newest first: `2026-11-15.zip`. */
export async function dailyCopies(user: string): Promise<string[]> {
  return (await files(`${folderOf(user)}history/`)).filter((n) => /^\d{4}-\d{2}-\d{2}\.zip$/.test(n)).sort().reverse()
}

async function read(path: string, names: string[]): Promise<File[]> {
  return Promise.all(
    names.map(async (name) => {
      const response = await fetch(here(path + encodeURIComponent(name)), { cache: 'no-store' })
      // Taken by the iPhone between the listing and now: as if not listed.
      if (response.status === 404) return undefined
      if (!response.ok) throw new DavError(`The server answered with error ${response.status}.`)
      return { name, content: readInboxFile(await response.text()) }
    }),
  ).then((files) => files.filter((f): f is File => f != null))
}

export interface Inbox {
  /** Left by the web app, not taken by the iPhone yet. */
  waiting: File[]
  /** Not applied by the iPhone: they wait for a decision here. */
  conflicts: File[]
}

export async function loadInbox(user: string): Promise<Inbox> {
  const inbox = `${folderOf(user)}inbox/`
  const conflicts = `${inbox}conflicts/`
  const [waiting, conflicted] = await Promise.all([list(inbox), list(conflicts)])
  const [waitingFiles, conflictFiles] = await Promise.all([read(inbox, waiting), read(conflicts, conflicted)])
  return { waiting: waitingFiles, conflicts: conflictFiles }
}

/** One save: one file in the inbox, applied by the iPhone whole or not at all. */
export async function send(user: string, operations: SyncOperation[]): Promise<void> {
  const inbox = `${folderOf(user)}inbox/`
  const { name, body } = inboxFile(operations)
  const put = () =>
    fetch(here(inbox + name), { method: 'PUT', body, headers: { 'Content-Type': 'application/json' } })
  let response = await put()
  if (response.status === 409) {
    // No inbox yet: the iPhone makes it on its first look, the web app on its first save.
    const made = await fetch(here(inbox), { method: 'MKCOL' })
    if (!made.ok && made.status !== 405) throw new DavError(`The inbox could not be made (error ${made.status}).`)
    response = await put()
  }
  if (!response.ok) throw new DavError(`The change could not be saved (error ${response.status}).`)
}

/**
 * Takes a file out of the inbox or its conflicts. False when it was gone
 * already: a waiting one the iPhone took in the meantime.
 */
export async function remove(user: string, name: string, from: 'waiting' | 'conflicts'): Promise<boolean> {
  const path = `${folderOf(user)}inbox/${from === 'conflicts' ? 'conflicts/' : ''}${encodeURIComponent(name)}`
  const response = await fetch(here(path), { method: 'DELETE' })
  if (response.status === 404) return false
  if (!response.ok) throw new DavError(`The file could not be removed (error ${response.status}).`)
  return true
}
