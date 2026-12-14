import type { IncomingMessage, ServerResponse } from 'node:http'

/** An answer that is a no: the status, a word for the reason, and what else the client should know. */
export class Refusal extends Error {
  readonly status: number
  readonly reason: string
  readonly details: Record<string, unknown>
  readonly headers: Record<string, string>

  constructor(status: number, reason: string, details: Record<string, unknown> = {}, headers: Record<string, string> = {}) {
    super(reason)
    this.status = status
    this.reason = reason
    this.details = details
    this.headers = headers
  }
}

export function sendJSON(res: ServerResponse, status: number, body: unknown, headers: Record<string, string> = {}): void {
  const text = JSON.stringify(body)
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': Buffer.byteLength(text), ...headers })
  res.end(res.req.method === 'HEAD' ? undefined : text)
}

export function sendNothing(res: ServerResponse, status: number, headers: Record<string, string> = {}): void {
  res.writeHead(status, headers)
  res.end()
}

/** The body, up to `limit` bytes. One byte more and it is refused with `reason`; the rest is not kept. */
export function readBody(req: IncomingMessage, limit: number, reason: string): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const declared = Number(req.headers['content-length'])
    if (Number.isFinite(declared) && declared > limit) {
      reject(new Refusal(413, reason, { limit }))
      return
    }
    const chunks: Buffer[] = []
    let size = 0
    const onData = (chunk: Buffer): void => {
      size += chunk.length
      if (size > limit) {
        stop()
        reject(new Refusal(413, reason, { limit }))
        return
      }
      chunks.push(chunk)
    }
    const onEnd = (): void => {
      stop()
      resolve(Buffer.concat(chunks))
    }
    // The client broke off or sent what is no HTTP. Its doing, not a failure here.
    const onError = (): void => {
      stop()
      reject(new Refusal(400, 'incomplete'))
    }
    const onClose = (): void => {
      stop()
      reject(new Refusal(400, 'incomplete'))
    }
    const stop = (): void => {
      req.off('data', onData)
      req.off('end', onEnd)
      req.off('error', onError)
      req.off('close', onClose)
    }
    req.on('data', onData)
    req.on('end', onEnd)
    req.on('error', onError)
    req.on('close', onClose)
  })
}

/** Larger than this, a body nobody asked for is not waited for: the connection is closed after the answer. */
const mostToDiscard = 64 * 1024 * 1024

/**
 * What to do with a body that an answer does not wait for — a no before the
 * upload was read, or after it grew too large. Read to its end and thrown
 * away, the client gets the answer on a connection it can go on using; cut
 * off, it may see only a broken connection. So it is read, unless it is huge
 * or has no stated end.
 */
export function discardBody(req: IncomingMessage, res: ServerResponse): void {
  if (req.complete) return
  const declared = Number(req.headers['content-length'])
  if (Number.isFinite(declared) && declared <= mostToDiscard) {
    req.resume()
    return
  }
  res.setHeader('Connection', 'close')
  res.once('finish', () => req.destroy())
}

const ownTag = /^\d+-[0-9a-f]{8}$/

/** The tags in `If-None-Match` or `If-Match`, without quotes and without the `W/` of a weak one. `*` is not a tag. */
export function tagsIn(header: string | undefined): string[] {
  if (header === undefined) return []
  return header
    .split(',')
    .map((part) => part.trim().replace(/^W\//, ''))
    .filter((part) => part.length >= 2 && part.startsWith('"') && part.endsWith('"'))
    .map((part) => part.slice(1, -1))
}

/**
 * The one tag a write is built on, as this server hands them out. Anything
 * else is not one. A `W/` in front is let pass: a proxy that compresses an
 * answer marks its tag as weak, and the tag still names the same bytes here.
 */
export function ownTagIn(header: string): string | undefined {
  const part = header.trim().replace(/^W\//, '')
  if (!part.startsWith('"') || !part.endsWith('"')) return undefined
  const tag = part.slice(1, -1)
  return ownTag.test(tag) ? tag : undefined
}

export function quoted(tag: string): string {
  return `"${tag}"`
}

/** One header's value: Node gives a list for a header sent twice. */
export function header(req: IncomingMessage, name: string): string | undefined {
  const value = req.headers[name]
  return Array.isArray(value) ? value[0] : value
}

export function cookie(req: IncomingMessage, name: string): string | undefined {
  for (const part of (req.headers.cookie ?? '').split(';')) {
    const equals = part.indexOf('=')
    if (equals > 0 && part.slice(0, equals).trim() === name) return part.slice(equals + 1).trim()
  }
  return undefined
}
