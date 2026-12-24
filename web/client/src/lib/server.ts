import { gzipSync, strToU8 } from 'fflate'
import { photosOf, readDocument, type SyncDocument } from './document'
import { LoadError } from './problem'

type Fetch = (address: URL, request?: RequestInit) => Promise<Response>

/** What the server has for whoever is signed in. */
export type Answer =
  | { kind: 'signedOut' }
  /** Nobody has uploaded yet. */
  | { kind: 'empty' }
  /** Still the revision the page has. */
  | { kind: 'unchanged' }
  | { kind: 'document'; document: SyncDocument; revision: string; dataset: string }

/** A day the server keeps a copy of: the document as it last stood on that day, in UTC. */
export interface Day {
  day: string
  /** When it was written. */
  updatedAt: string
}

/** What the server makes of a write. Whatever else it says is thrown. */
export type WriteAnswer =
  | { kind: 'written'; revision: string }
  /** Somebody else wrote first: there is another revision than the one this was made on. */
  | { kind: 'outdated' }
  | { kind: 'signedOut' }

/**
 * The sync server (`web/server`), asked by the page it serves: its answers
 * under `/api`, described in its README. The browser keeps the sign-in, in a
 * cookie the page never sees.
 *
 * Addresses are built from the origin: a page opened with a login in its
 * address (`https://alex:…@host/`) cannot fetch a relative path.
 */
export class Server {
  constructor(
    readonly origin: string,
    private readonly send: Fetch = (address, request) => fetch(address, request),
  ) {}

  /**
   * Whether it is this server that serves the page. The other one, Apache
   * with the iPhone's backup under `/dav`, has nothing at this path. One
   * that fails is neither: taking it for Apache would look for a backup.
   */
  async isHere(): Promise<boolean> {
    const response = await this.ask('/api/version')
    if (response.status >= 500) throw refused(response)
    const version = (await response.json().catch(() => undefined)) as { api?: unknown } | undefined
    return typeof version?.api === 'number'
  }

  /** Signs in, or says why not. */
  async signIn(user: string, password: string): Promise<string | undefined> {
    const response = await this.ask('/api/session', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ user, password }),
    })
    if (response.ok) return undefined
    switch (response.status) {
      // 400: longer than any name or password there can be.
      case 400:
      case 401:
        return 'The server did not accept the user name or password.'
      case 403:
        return unknownAddress
      case 429:
        return `Too many wrong passwords. The server takes the next one in ${wait(Number(response.headers.get('Retry-After')))}.`
      case 503:
        return 'The server has a lot to do right now. Try again in a moment.'
      default:
        return refused(response).message
    }
  }

  /** Ends the session on the server too, so that its cookie is worth nothing to anybody. */
  async signOut(): Promise<void> {
    const response = await this.ask('/api/session', { method: 'DELETE' })
    if (!response.ok && response.status !== 401) throw refused(response)
  }

  /** Whose data this is; nobody's while nobody is signed in. */
  async user(): Promise<string | undefined> {
    const response = await this.ask('/api/session')
    if (response.status === 401) return undefined
    if (!response.ok) throw refused(response)
    return ((await response.json()) as { user: string }).user
  }

  /** The document, unless it is still `known`, the revision the page has. */
  async document(known?: string): Promise<Answer> {
    const response = await this.ask('/api/data', known === undefined ? {} : { headers: { 'If-None-Match': known } })
    if (response.status === 401) return { kind: 'signedOut' }
    if (response.status === 304) return { kind: 'unchanged' }
    if (response.status === 204) return { kind: 'empty' }
    return {
      kind: 'document',
      document: readDocument(await this.bytes(response)),
      revision: response.headers.get('ETag') ?? '',
      dataset: response.headers.get('X-Dataset-Id') ?? '',
    }
  }

  /** Writes the document over the revision it was made on: one line that names its photos, then the document, gzipped. */
  async write(document: SyncDocument, over: { revision: string; dataset: string }): Promise<WriteAnswer> {
    const photos = strToU8(JSON.stringify({ photos: photosOf(document) }) + '\n')
    const response = await this.ask('/api/data', {
      method: 'PUT',
      headers: { 'If-Match': over.revision, 'X-Dataset-Id': over.dataset, 'X-Sync-Format': String(document.syncFormat) },
      body: new Blob([photos, gzipSync(strToU8(JSON.stringify(document)))]),
    })
    if (response.ok) return { kind: 'written', revision: response.headers.get('ETag') ?? '' }
    switch (response.status) {
      case 401:
        return { kind: 'signedOut' }
      case 412:
        return { kind: 'outdated' }
      case 403:
        throw new LoadError(unknownAddress)
      case 409: {
        const { error } = (await response.json().catch(() => ({}))) as { error?: string }
        if (error === 'dataset_changed') throw replaced()
        throw new LoadError('Another device writes a newer format now.', 'Update HippoTrophy Web to go on writing.')
      }
      case 413:
        throw new LoadError('This is more data than the server takes.')
      case 503:
        throw busy()
      default:
        throw refused(response)
    }
  }

  /** A photo's bytes, for a backup to keep. Nothing when nobody is signed in any more. */
  async photo(hash: string): Promise<Uint8Array | undefined> {
    const response = await this.ask(`/api/photos/${hash}`)
    if (response.status === 401) return undefined
    if (response.status === 404) throw new LoadError('A photo is not on the server any more.', 'Export without photos, or reload the page and try again.')
    return this.bytes(response)
  }

  /** Brings a photo to the server, where it is kept by its hash. False when nobody is signed in any more. */
  async addPhoto(hash: string, bytes: Uint8Array): Promise<boolean> {
    const response = await this.ask(`/api/photos/${hash}`, { method: 'PUT', body: new Blob([bytes as BlobPart]) })
    if (response.ok) return true
    switch (response.status) {
      case 401:
        return false
      case 403:
        throw new LoadError(unknownAddress)
      case 413:
        throw new LoadError('A photo is larger than the server takes.')
      case 503:
        throw busy()
      default:
        throw refused(response)
    }
  }

  /** The days the server keeps a copy of, the latest first. Nothing when nobody is signed in any more. */
  async days(): Promise<Day[] | undefined> {
    const response = await this.ask('/api/history')
    if (response.status === 401) return undefined
    if (!response.ok) throw refused(response)
    return ((await response.json()) as { days: Day[] }).days
  }

  /** The document as it last stood on one of these days. */
  async day(day: string): Promise<SyncDocument | undefined> {
    const response = await this.ask(`/api/history/${day}`)
    if (response.status === 401) return undefined
    if (response.status === 404) throw new LoadError('The server does not keep that day any more.', 'Close this and open it again to see what it keeps.')
    return readDocument(await this.bytes(response))
  }

  /** Where a photo is, by its hash: for an image, which the browser asks for with the same cookie. */
  photoAddress(hash: string): string {
    return new URL(`/api/photos/${hash}`, this.origin).href
  }

  private async bytes(response: Response): Promise<Uint8Array> {
    if (!response.ok) throw refused(response)
    const bytes = await response.arrayBuffer().catch(() => {
      throw unreachable()
    })
    return new Uint8Array(bytes)
  }

  private async ask(path: string, request: RequestInit = {}): Promise<Response> {
    try {
      return await this.send(new URL(path, this.origin), { cache: 'no-store', ...request })
    } catch {
      throw unreachable()
    }
  }
}

const unknownAddress =
  'The server does not know itself under this address. A reverse proxy in front of it has to pass on the name the browser asked for.'

/** The server was set up anew, or somebody else signed in: a change made here belongs to other data. */
export function replaced(): LoadError {
  return new LoadError('The server has other data now than this page was loaded with.', 'Nothing was saved. Reload the page to see it.')
}

function unreachable(): LoadError {
  return new LoadError('The server could not be reached.', 'Check whether you are in a network that leads there, then reload.')
}

function busy(): LoadError {
  return new LoadError('The server has a lot to do right now.', 'Try again in a moment.')
}

function refused(response: Response): LoadError {
  return new LoadError(`The server answered with error ${response.status}.`)
}

/** As the app says it (`ServerProblem`). */
function wait(seconds: number): string {
  const minutes = Math.max(1, Math.ceil((seconds || 0) / 60))
  return minutes === 1 ? 'a minute' : `${minutes} minutes`
}
