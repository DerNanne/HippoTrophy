import { open } from 'node:fs/promises'
import type { IncomingMessage, ServerResponse } from 'node:http'
import { extname, join, resolve, sep } from 'node:path'
import { pipeline } from 'node:stream/promises'
import { header, Refusal, sendNothing, tagsIn } from './http.ts'

const types: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.webmanifest': 'application/manifest+json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.ico': 'image/x-icon',
  '.woff2': 'font/woff2',
  '.txt': 'text/plain; charset=utf-8',
  '.map': 'application/json; charset=utf-8',
}

/**
 * The built web app, file by file, for everyone: the page holds nobody's
 * training, it signs in to read it. What Vite names after its contents under
 * assets/ is kept by the browser; everything else is asked for again.
 */
export async function sendStatic(req: IncomingMessage, res: ServerResponse, folder: string | undefined, path: string): Promise<void> {
  if (req.method !== 'GET' && req.method !== 'HEAD') throw new Refusal(405, 'method_not_allowed', {}, { Allow: 'GET, HEAD' })
  if (folder === undefined) throw new Refusal(404, 'not_found')

  let wanted: string
  try {
    wanted = decodeURIComponent(path)
  } catch {
    throw new Refusal(400, 'bad_path')
  }
  if (wanted.endsWith('/')) wanted += 'index.html'
  // Nothing outside the folder, and nothing hidden inside it.
  const root = resolve(folder)
  const file = resolve(join(root, wanted))
  if (wanted.includes('\0') || !file.startsWith(root + sep) || wanted.split('/').some((part) => part.startsWith('.'))) {
    throw new Refusal(404, 'not_found')
  }

  let handle
  try {
    handle = await open(file, 'r')
  } catch {
    throw new Refusal(404, 'not_found')
  }
  try {
    const stats = await handle.stat()
    if (!stats.isFile()) throw new Refusal(404, 'not_found')
    const tag = `"${stats.size.toString(16)}-${Math.floor(stats.mtimeMs).toString(16)}"`
    const headers = {
      'Content-Type': types[extname(file).toLowerCase()] ?? 'application/octet-stream',
      'Cache-Control': wanted.startsWith('/assets/') ? 'public, max-age=31536000, immutable' : 'no-cache',
      ETag: tag,
    }
    if (tagsIn(header(req, 'if-none-match')).includes(tag.slice(1, -1))) {
      sendNothing(res, 304, headers)
      return
    }
    res.writeHead(200, { ...headers, 'Content-Length': stats.size })
    if (req.method === 'HEAD') {
      res.end()
      return
    }
    await pipeline(handle.createReadStream({ autoClose: false }), res)
  } finally {
    await handle.close()
  }
}
