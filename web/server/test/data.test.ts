import { readdir, readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { describe, expect, test } from 'vitest'
import type { Meta } from '../src/store.ts'
import { connect } from 'node:net'
import { setTimeout as sleep } from 'node:timers/promises'
import { bench, datasetId, device, document, raw, read, sha256, tag, write } from './helpers.ts'

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/

describe('the revision', () => {
  test('an account that has written nothing has a dataset id and no document', async () => {
    const server = await bench()
    const alex = await device(server)
    const { response, bytes } = await read(server, alex)
    expect(response.status).toBe(204)
    expect(response.headers.get('x-dataset-id')).toMatch(uuid)
    expect(response.headers.get('etag')).toBeNull()
    expect(response.headers.get('x-sync-format')).toBeNull()
    expect(bytes.length).toBe(0)
    // And the same one the next time it is asked.
    expect(await datasetId(server, alex)).toBe(response.headers.get('x-dataset-id'))
  })

  test('the first write is revision 1, named after its bytes', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const response = await write(server, alex, one, null)
    expect(response.status).toBe(201)
    expect(response.headers.get('etag')).toBe(tag(1, one))
    expect(response.headers.get('x-sync-format')).toBe('3')
    expect(response.headers.get('x-dataset-id')).toBe(await datasetId(server, alex))
    expect(await response.json()).toEqual({ rev: 1, etag: tag(1, one).slice(1, -1) })
  })

  test('what was written is what is read, byte for byte', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    await write(server, alex, one, null)
    const { response, bytes } = await read(server, alex)
    expect(response.status).toBe(200)
    expect(response.headers.get('content-type')).toBe('application/gzip')
    expect(response.headers.get('content-encoding')).toBeNull()
    expect(response.headers.get('content-length')).toBe(String(one.length))
    expect(response.headers.get('etag')).toBe(tag(1, one))
    expect(response.headers.get('x-sync-format')).toBe('3')
    expect(bytes.equals(one)).toBe(true)
  })

  test('HEAD says the same without the document', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    await write(server, alex, one, null)
    const response = await fetch(`${server.url}/api/data`, { method: 'HEAD', headers: alex })
    expect(response.status).toBe(200)
    expect(response.headers.get('etag')).toBe(tag(1, one))
    expect(response.headers.get('content-length')).toBe(String(one.length))
    expect((await response.arrayBuffer()).byteLength).toBe(0)
  })

  test('asked with the tag it has, a client is told so and sent nothing', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    await write(server, alex, one, null)
    for (const method of ['GET', 'HEAD']) {
      const same = await fetch(`${server.url}/api/data`, { method, headers: { ...alex, 'If-None-Match': tag(1, one) } })
      expect(same.status).toBe(304)
      expect(same.headers.get('etag')).toBe(tag(1, one))
      expect(same.headers.get('x-dataset-id')).toBe(await datasetId(server, alex))
      expect(same.headers.get('x-sync-format')).toBe('3')
    }
    const other = await read(server, alex, { 'If-None-Match': '"1-00000000"' })
    expect(other.response.status).toBe(200)
    expect(other.bytes.equals(one)).toBe(true)
  })

  test('a write on the current revision is the next one', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    await write(server, alex, one, null)
    const response = await write(server, alex, two, tag(1, one))
    expect(response.status).toBe(200)
    expect(response.headers.get('etag')).toBe(tag(2, two))
    expect((await read(server, alex)).bytes.equals(two)).toBe(true)
  })

  test('a write on an older revision is refused and told the current one', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    await write(server, alex, one, null)
    await write(server, alex, two, tag(1, one))
    const late = await write(server, alex, document('three'), tag(1, one))
    expect(late.status).toBe(412)
    expect(late.headers.get('etag')).toBe(tag(2, two))
    expect(await late.json()).toEqual({ error: 'precondition_failed', etag: tag(2, two).slice(1, -1) })
    const { response, bytes } = await read(server, alex)
    expect(response.headers.get('etag')).toBe(tag(2, two))
    expect(bytes.equals(two)).toBe(true)
  })

  test('of two writes on one revision, one is taken', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    await write(server, alex, one, null)
    const id = await datasetId(server, alex)
    const here = document('written here')
    const there = document('written there')
    const answers = await Promise.all([
      write(server, alex, here, tag(1, one), { datasetId: id }),
      write(server, alex, there, tag(1, one), { datasetId: id }),
    ])
    expect(answers.map((answer) => answer.status).sort()).toEqual([200, 412])
    const taken = answers[0]?.status === 200 ? here : there
    const { response, bytes } = await read(server, alex)
    expect(response.headers.get('etag')).toBe(tag(2, taken))
    expect(bytes.equals(taken)).toBe(true)
  })

  test('a first write is refused once there is a document', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    await write(server, alex, one, null)
    const again = await write(server, alex, document('another first'), null)
    expect(again.status).toBe(412)
    expect(again.headers.get('etag')).toBe(tag(1, one))
  })

  test('a write built on a revision is refused while there is none', async () => {
    const server = await bench()
    const alex = await device(server)
    const response = await write(server, alex, document('one'), '"3-0a0b0c0d"')
    expect(response.status).toBe(412)
    expect(response.headers.get('etag')).toBeNull()
    expect((await read(server, alex)).response.status).toBe(204)
  })

  test('a write that does not say what it builds on is refused', async () => {
    const server = await bench()
    const alex = await device(server)
    const response = await fetch(`${server.url}/api/data`, {
      method: 'PUT',
      headers: { ...alex, 'X-Dataset-Id': await datasetId(server, alex), 'X-Sync-Format': '3' },
      body: Buffer.concat([Buffer.from('{"photos":[]}\n'), document('one')]),
    })
    expect(response.status).toBe(428)
    expect(await response.json()).toEqual({ error: 'precondition_required' })
  })

  test('a write for another dataset is refused before anything else is looked at', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    await write(server, alex, one, null)
    const elsewhere = '0a1b2c3d-0000-4000-8000-000000000001'
    for (const on of [tag(1, one), '"7-0a0b0c0d"']) {
      const response = await write(server, alex, document('two'), on, { datasetId: elsewhere, format: 1 })
      expect(response.status).toBe(409)
      expect(response.headers.get('x-dataset-id')).toBe(await datasetId(server, alex))
      expect(await response.json()).toEqual({ error: 'dataset_changed', datasetId: await datasetId(server, alex) })
    }
    expect((await read(server, alex)).bytes.equals(one)).toBe(true)
  })

  test('headers that are not what they should be are refused as such', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    await write(server, alex, one, null)
    const refusedWith = async (headers: Record<string, string>): Promise<unknown> => {
      const response = await write(server, alex, document('two'), tag(1, one), { headers })
      expect(response.status).toBe(400)
      return ((await response.json()) as { error: string }).error
    }
    expect(await refusedWith({ 'X-Sync-Format': 'three' })).toBe('bad_sync_format')
    expect(await refusedWith({ 'X-Sync-Format': '0' })).toBe('bad_sync_format')
    expect(await refusedWith({ 'X-Dataset-Id': 'mine' })).toBe('bad_dataset_id')
    // Anything goes, two tags, and both conditions at once: none of them says one revision.
    expect(await refusedWith({ 'If-Match': '*' })).toBe('bad_precondition')
    expect(await refusedWith({ 'If-Match': `${tag(1, one)}, "2-0a0b0c0d"` })).toBe('bad_precondition')
    expect(await refusedWith({ 'If-None-Match': '*' })).toBe('bad_precondition')
    expect((await read(server, alex)).bytes.equals(one)).toBe(true)
  })

  test('a tag that a proxy on the way marked as weak still names its revision', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    await write(server, alex, one, null)
    expect((await write(server, alex, two, `W/${tag(1, one)}`)).status).toBe(200)
    // And a weak one that is not current is as stale as a strong one.
    expect((await write(server, alex, document('three'), `W/${tag(1, one)}`)).status).toBe(412)
    expect((await read(server, alex)).bytes.equals(two)).toBe(true)
  })

  test('the dataset id in capitals, as a client that keeps it as a UUID may send it, is the same id', async () => {
    const server = await bench()
    const alex = await device(server)
    const id = await datasetId(server, alex)
    expect(id).toBe(id.toLowerCase())
    expect((await write(server, alex, document('one'), null, { datasetId: id.toUpperCase() })).status).toBe(201)
  })

  test('what is not gzip is not taken', async () => {
    const server = await bench()
    const alex = await device(server)
    for (const bytes of [Buffer.from('{"syncFormat":3}'), Buffer.alloc(0)]) {
      const response = await write(server, alex, bytes, null)
      expect(response.status).toBe(400)
      expect(await response.json()).toEqual({ error: 'not_gzip' })
    }
    expect((await read(server, alex)).response.status).toBe(204)
  })

  test('a write without its first line is not taken', async () => {
    const server = await bench()
    const alex = await device(server)
    const headers = { ...alex, 'X-Dataset-Id': await datasetId(server, alex), 'X-Sync-Format': '3', 'If-None-Match': '*' }
    const bodies = [
      Buffer.from('{"photos":[]}'),
      Buffer.concat([Buffer.from('photos: none\n'), document('one')]),
      Buffer.concat([Buffer.from('{}\n'), document('one')]),
      Buffer.concat([Buffer.from('{"photos":["not a hash"]}\n'), document('one')]),
      Buffer.concat([Buffer.from(`{"photos":["${'A'.repeat(64)}"]}\n`), document('one')]),
    ]
    for (const body of bodies) {
      const response = await fetch(`${server.url}/api/data`, { method: 'PUT', headers, body })
      expect(response.status).toBe(400)
      expect(await response.json()).toEqual({ error: 'bad_envelope' })
    }
    expect((await read(server, alex)).response.status).toBe(204)
  })

  test('each account has its own', async () => {
    const server = await bench()
    const alex = await device(server, 'alex')
    const sam = await device(server, 'sam')
    expect(await datasetId(server, alex)).not.toBe(await datasetId(server, sam))
    const one = document('what alex trains')
    await write(server, alex, one, null)
    expect((await read(server, sam)).response.status).toBe(204)
    // The dataset of one is another dataset to the other.
    const across = await write(server, sam, document('what sam trains'), null, { datasetId: await datasetId(server, alex) })
    expect(across.status).toBe(409)
    expect((await read(server, alex)).bytes.equals(one)).toBe(true)
  })
})

describe('the format', () => {
  test('never goes back', async () => {
    const server = await bench()
    const alex = await device(server)
    const newer = document('written by a newer app')
    await write(server, alex, newer, null, { format: 4 })
    const response = await write(server, alex, document('written by an older app'), tag(1, newer), { format: 3 })
    expect(response.status).toBe(409)
    expect(response.headers.get('x-sync-format')).toBe('4')
    expect(await response.json()).toEqual({ error: 'format_too_old', syncFormat: 4 })
    const { response: kept, bytes } = await read(server, alex)
    expect(kept.headers.get('x-sync-format')).toBe('4')
    expect(bytes.equals(newer)).toBe(true)
  })

  test('stays or rises, however far', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    const three = document('three')
    expect((await write(server, alex, one, null, { format: 3 })).status).toBe(201)
    expect((await write(server, alex, two, tag(1, one), { format: 3 })).status).toBe(200)
    // The server knows nothing of format 9 and keeps it all the same.
    const risen = await write(server, alex, three, tag(2, two), { format: 9 })
    expect(risen.status).toBe(200)
    expect(risen.headers.get('x-sync-format')).toBe('9')
  })

  test('an older format is told so even when it is behind as well', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    await write(server, alex, one, null, { format: 3 })
    await write(server, alex, two, tag(1, one), { format: 4 })
    const response = await write(server, alex, document('three'), tag(1, one), { format: 3 })
    expect(response.status).toBe(409)
    expect(((await response.json()) as { error: string }).error).toBe('format_too_old')
  })
})

describe('the limits', () => {
  const small = { data: 2000, envelope: 300, photo: 500 }

  test('a document over the limit is refused', async () => {
    const server = await bench({ limits: small })
    const alex = await device(server)
    const large = Buffer.concat([document('one'), Buffer.alloc(small.data)])
    const response = await write(server, alex, large, null)
    expect(response.status).toBe(413)
    expect(await response.json()).toEqual({ error: 'data_too_large', limit: small.data })
    expect((await read(server, alex)).response.status).toBe(204)
  })

  test('a document at the limit is taken', async () => {
    const server = await bench({ limits: small })
    const alex = await device(server)
    const one = document('one')
    const exactly = Buffer.concat([one, Buffer.alloc(small.data - one.length)])
    expect((await write(server, alex, exactly, null)).status).toBe(201)
  })

  test('a first line over the limit is refused', async () => {
    const server = await bench({ limits: small })
    const alex = await device(server)
    const photos = Array.from({ length: 6 }, (_, index) => sha256(`photo ${index}`))
    const response = await write(server, alex, document('one'), null, { photos })
    expect(response.status).toBe(413)
    expect(await response.json()).toEqual({ error: 'envelope_too_large', limit: small.envelope })
  })

  test('an upload announced as too large is refused before it is here', async () => {
    const server = await bench({ limits: small })
    const alex = await device(server)
    const headers = {
      ...alex,
      'X-Dataset-Id': await datasetId(server, alex),
      'X-Sync-Format': '3',
      'If-None-Match': '*',
      'Content-Length': '50000',
    }
    const answer = await raw(server, 'PUT', '/api/data', headers, Buffer.from('{"photos":[]}\n'))
    expect(answer.status).toBe(413)
    expect(JSON.parse(answer.body.toString())).toMatchObject({ error: 'data_too_large' })
  })

  test('the limits are what /api/version says', async () => {
    const server = await bench({ limits: small })
    const response = await fetch(`${server.url}/api/version`)
    expect(((await response.json()) as { limits: unknown }).limits).toEqual(small)
  })
})

describe('on the volume', () => {
  test('meta.json names the one file there is, and the file holds the bytes', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    await write(server, alex, one, null)
    await write(server, alex, two, tag(1, one))

    const [account] = await readdir(join(server.folder, 'accounts'))
    const folder = join(server.folder, 'accounts', account ?? '')
    const meta = JSON.parse(await readFile(join(folder, 'meta.json'), 'utf8')) as Meta
    expect(meta).toMatchObject({
      version: 1,
      datasetId: await datasetId(server, alex),
      rev: 2,
      etag: tag(2, two).slice(1, -1),
      syncFormat: 3,
      updatedAt: server.now().toISOString(),
      size: two.length,
      photoHashes: [],
    })
    expect(await readdir(join(folder, 'revisions'))).toEqual([meta.currentFile])
    expect((await readFile(join(folder, 'revisions', meta.currentFile ?? ''))).equals(two)).toBe(true)
  })
})

describe('a client that leaves', () => {
  test('before its answer has begun is nothing to write down', async () => {
    const lines: string[] = []
    const server = await bench({ log: (line) => void lines.push(line) })
    const alex = await device(server)
    await write(server, alex, document('one'), null)
    const [hostname, port] = server.host.split(':')
    const asked = 12
    for (let client = 0; client < asked; client += 1) {
      const socket = connect(Number(port), hostname)
      // Asks for the document and hangs up without waiting for it.
      socket.write(`GET /api/data HTTP/1.1\r\nHost: ${server.host}\r\nAuthorization: ${alex.Authorization}\r\n\r\n`, () => socket.destroy())
    }
    const answered = (): number => lines.filter((line) => line.includes('GET /api/data ')).length
    for (let tries = 0; tries < 300 && answered() < asked; tries += 1) await sleep(10)
    expect(answered()).toBe(asked)
    expect(lines.filter((line) => line.includes('broke off') || line.includes('failed'))).toEqual([])
    // The server goes on answering.
    expect((await read(server, alex)).response.status).toBe(200)
  })
})
