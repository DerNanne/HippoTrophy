import { readBackup, type BackupFile } from './backup'
import { backupView, photoHash } from './backupView'
import { loadInbox, type Inbox } from './dav'
import { lastChange, type SyncDocument } from './document'
import { LoadError } from './problem'
import type { Server } from './server'

/** What the pages show, from whichever server serves them. */
export interface Loaded {
  user: string
  file: BackupFile
  /** The photos that came with the backup; the sync server's stay there until one is shown. */
  photos: Map<string, Uint8Array>
  /** What the web app left for the iPhone, and what the iPhone could not apply. */
  inbox: Inbox
  /** From the sync server, where a save is in at once and nothing waits for the iPhone: the revision this is, and when somebody last changed something. */
  synced?: { revision: string; changedAt?: string; photoAddress: (name: string) => string }
}

/** An exercise's photo by the name the file has for it: its bytes, or where the server has it. */
export function photoOf(data: Loaded, name: string): Uint8Array | string | undefined {
  return data.synced ? data.synced.photoAddress(name) : data.photos.get(name)
}

/** What becomes of a save, for beside the button. */
export function afterSaving(data: Loaded): string {
  return data.synced ? 'Your other devices have it the next time they sync.' : 'Saved changes wait on the server until the iPhone takes them.'
}

export function fromDocument(document: SyncDocument, revision: string, user: string, server: Server): Loaded {
  return {
    user,
    file: backupView(document),
    photos: new Map(),
    inbox: { waiting: [], conflicts: [] },
    synced: { revision, changedAt: lastChange(document), photoAddress: (name) => server.photoAddress(photoHash(name)) },
  }
}

/**
 * On this page's server, built from the origin: a page opened with the login
 * in its address (`https://alex:…@host/`) cannot fetch a relative path, and
 * the browser sends the login it keeps for the origin anyway.
 */
function here(path: string): URL {
  return new URL(path, location.origin)
}

/** The signed-in user's newest backup, from Apache, which serves this page too. */
export async function loadBackup(): Promise<Loaded> {
  const who = await fetch(here('/whoami'), { cache: 'no-store' })
  const user = who.headers.get('X-Remote-User')?.trim()
  if (!user) throw new LoadError('The server did not say who is signed in.', 'Reload the page and sign in again.')
  const response = await fetch(here(`/dav/${encodeURIComponent(user)}/HippoTrophy/backup.zip`), { cache: 'no-store' })
  if (response.status === 404) {
    throw new LoadError(
      'There is no backup here yet.',
      `In the iPhone app, connect Settings → Sync to ${location.origin}/dav/${encodeURIComponent(user)}/. The first upload comes right after.`,
    )
  }
  if (!response.ok) throw new LoadError(`The server answered with error ${response.status}.`)
  const { file, photos } = readBackup(new Uint8Array(await response.arrayBuffer()))
  return { user, file, photos, inbox: await loadInbox(user) }
}
