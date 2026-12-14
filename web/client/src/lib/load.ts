import { readBackup, type BackupFile } from './backup'
import { loadInbox, type Inbox } from './dav'

export interface Loaded {
  user: string
  file: BackupFile
  photos: Map<string, Uint8Array>
  /** Where the iPhone app connects to. */
  address: string
  /** What the web app left for the iPhone, and what the iPhone could not apply. */
  inbox: Inbox
}

export class LoadError extends Error {
  constructor(message: string, readonly hint?: string) {
    super(message)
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

/** The signed-in user's newest backup, from the same server that serves this page. */
export async function load(): Promise<Loaded> {
  const who = await fetch(here('/whoami'), { cache: 'no-store' })
  const user = who.headers.get('X-Remote-User')?.trim()
  if (!user) throw new LoadError('The server did not say who is signed in.', 'Reload the page and sign in again.')
  const address = `${location.origin}/dav/${encodeURIComponent(user)}/`
  const response = await fetch(here(`/dav/${encodeURIComponent(user)}/HippoTrophy/backup.zip`), { cache: 'no-store' })
  if (response.status === 404) {
    throw new LoadError(
      'There is no backup here yet.',
      `In the iPhone app, connect Settings → Sync to ${address}. The first upload comes right after.`,
    )
  }
  if (!response.ok) throw new LoadError(`The server answered with error ${response.status}.`)
  const { file, photos } = readBackup(new Uint8Array(await response.arrayBuffer()))
  return { user, file, photos, address, inbox: await loadInbox(user) }
}
