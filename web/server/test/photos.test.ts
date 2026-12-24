import { readdir, readFile } from 'node:fs/promises'
import { request, type ClientRequest } from 'node:http'
import { join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'
import { describe, expect, test } from 'vitest'
import type { Meta } from '../src/store.ts'
import { bench, device, document, read, sha256, tag, write, type Bench, type Headers } from './helpers.ts'

const photo = Buffer.from('what a camera made of a cable tower')
const name = sha256(photo)

function upload(server: Bench, who: Headers, as: string, bytes: Uint8Array): Promise<Response> {
  return fetch(`${server.url}/api/photos/${as}`, { method: 'PUT', headers: who, body: bytes })
}

async function listed(server: Bench, who: Headers): Promise<string[]> {
  const response = await fetch(`${server.url}/api/photos`, { headers: who })
  expect(response.status).toBe(200)
  return ((await response.json()) as { photos: string[] }).photos
}

describe('photos', () => {
  test('one sent under the hash of its bytes is taken and read back as sent', async () => {
    const server = await bench()
    const alex = await device(server)
    expect((await upload(server, alex, name, photo)).status).toBe(201)
    const response = await fetch(`${server.url}/api/photos/${name}`, { headers: alex })
    expect(response.status).toBe(200)
    expect(response.headers.get('content-type')).toBe('image/jpeg')
    expect(response.headers.get('content-length')).toBe(String(photo.length))
    expect(Buffer.from(await response.arrayBuffer()).equals(photo)).toBe(true)
    expect(await listed(server, alex)).toEqual([name])
  })

  test('one that is there is not sent twice', async () => {
    const server = await bench()
    const alex = await device(server)
    expect((await fetch(`${server.url}/api/photos/${name}`, { method: 'HEAD', headers: alex })).status).toBe(404)
    await upload(server, alex, name, photo)
    expect((await fetch(`${server.url}/api/photos/${name}`, { method: 'HEAD', headers: alex })).status).toBe(200)
    expect((await upload(server, alex, name, photo)).status).toBe(204)
    expect(await listed(server, alex)).toEqual([name])
  })

  test('one sent under another hash is refused and not kept', async () => {
    const server = await bench()
    const alex = await device(server)
    const response = await upload(server, alex, sha256('some other bytes'), photo)
    expect(response.status).toBe(422)
    expect(await response.json()).toEqual({ error: 'hash_mismatch' })
    expect(await listed(server, alex)).toEqual([])
  })

  test('one that is there is not written over by other bytes under its name', async () => {
    const server = await bench()
    const alex = await device(server)
    await upload(server, alex, name, photo)
    expect((await upload(server, alex, name, Buffer.from('something else'))).status).toBe(422)
    const response = await fetch(`${server.url}/api/photos/${name}`, { headers: alex })
    expect(Buffer.from(await response.arrayBuffer()).equals(photo)).toBe(true)
  })

  test('one over the limit is refused', async () => {
    const server = await bench({ limits: { data: 2000, envelope: 300, photo: 20 } })
    const alex = await device(server)
    const response = await upload(server, alex, name, photo)
    expect(response.status).toBe(413)
    expect(await response.json()).toEqual({ error: 'photo_too_large', limit: 20 })
    expect(await listed(server, alex)).toEqual([])
  })

  test('nothing is a photo that is not named by 64 hex digits in small letters', async () => {
    const server = await bench()
    const alex = await device(server)
    for (const wrong of [name.toUpperCase(), name.slice(1), `${name}0`, `${name}.jpg`, 'cable-tower']) {
      expect((await upload(server, alex, wrong, photo)).status).toBe(404)
      expect((await fetch(`${server.url}/api/photos/${wrong}`, { headers: alex })).status).toBe(404)
    }
    expect(await listed(server, alex)).toEqual([])
  })

  test('no client deletes a photo', async () => {
    const server = await bench()
    const alex = await device(server)
    await upload(server, alex, name, photo)
    const response = await fetch(`${server.url}/api/photos/${name}`, { method: 'DELETE', headers: alex })
    expect(response.status).toBe(405)
    expect(response.headers.get('allow')).toBe('GET, HEAD, PUT')
    expect(await listed(server, alex)).toEqual([name])
  })

  test('the photos of one account are not there for another', async () => {
    const server = await bench()
    const alex = await device(server, 'alex')
    const sam = await device(server, 'sam')
    await upload(server, alex, name, photo)
    expect((await fetch(`${server.url}/api/photos/${name}`, { headers: sam })).status).toBe(404)
    expect(await listed(server, sam)).toEqual([])
  })
})

describe('a document and its photos', () => {
  test('a document naming a photo that is not here is refused, and told which', async () => {
    const server = await bench()
    const alex = await device(server)
    const other = sha256('a photo still on the phone')
    await upload(server, alex, name, photo)
    const response = await write(server, alex, document('one'), null, { photos: [name, other] })
    expect(response.status).toBe(422)
    expect(await response.json()).toEqual({ error: 'photos_missing', missing: [other] })
    expect((await read(server, alex)).response.status).toBe(204)
  })

  test('once its photos are here it is taken, and the list is kept with it', async () => {
    const server = await bench()
    const alex = await device(server)
    const second = Buffer.from('what a camera made of a leg press')
    await upload(server, alex, name, photo)
    await upload(server, alex, sha256(second), second)
    const one = document('one')
    // Named twice and out of order: kept once each, in order.
    const response = await write(server, alex, one, null, { photos: [sha256(second), name, name] })
    expect(response.status).toBe(201)

    const [account] = await readdir(join(server.folder, 'accounts'))
    const meta = JSON.parse(await readFile(join(server.folder, 'accounts', account ?? '', 'meta.json'), 'utf8')) as Meta
    expect(meta.photoHashes).toEqual([name, sha256(second)].sort())

    // The next document names none; the photos stay all the same.
    expect((await write(server, alex, document('two'), tag(1, one))).status).toBe(200)
    expect(await listed(server, alex)).toEqual([name, sha256(second)].sort())
  })

  test('the photos are looked at after the revision: who is behind is told that first', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    await write(server, alex, one, null)
    await write(server, alex, two, tag(1, one))
    const response = await write(server, alex, document('three'), tag(1, one), { photos: [sha256('not here')] })
    expect(response.status).toBe(412)
  })
})

/** Begins sending a photo and stops after the first few bytes: the rest is still to come. */
function beginUpload(server: Bench, who: Headers, as: string, bytes: Uint8Array): { outgoing: ClientRequest; answer: Promise<number> } {
  const [hostname, port] = server.host.split(':')
  let outgoing!: ClientRequest
  const answer = new Promise<number>((resolve, reject) => {
    outgoing = request(
      { hostname, port, method: 'PUT', path: `/api/photos/${as}`, headers: { ...who, 'Content-Length': String(bytes.length) } },
      (incoming) => {
        incoming.resume()
        incoming.on('end', () => resolve(incoming.statusCode ?? 0))
      },
    )
    outgoing.on('error', reject)
    outgoing.write(bytes.subarray(0, 4))
  })
  return { outgoing, answer }
}

describe('uploads on their way', () => {
  test('beyond what memory has room for, the next one is told to come back, and gets through once there is room', async () => {
    const slow = Buffer.from('a photo that takes its time over a bad line, sixty bytes long')
    const other = Buffer.from('another photo, sent while the first one is still on its way')
    const server = await bench({ uploadsHeld: slow.length + other.length - 1 })
    const alex = await device(server)

    let first = beginUpload(server, alex, sha256(slow), slow)
    // Until the server has begun to take the first, the other one still fits.
    let answer = await upload(server, alex, sha256(other), other)
    for (let tries = 0; tries < 100 && answer.status !== 503; tries += 1) {
      // It may even have been the first that was told to come back.
      if ((await Promise.race([first.answer, sleep(10)])) === 503) {
        first.outgoing.destroy()
        first = beginUpload(server, alex, sha256(slow), slow)
      }
      answer = await upload(server, alex, sha256(other), other)
    }
    expect(answer.status).toBe(503)
    expect(answer.headers.get('retry-after')).toBe('2')
    expect(await answer.json()).toEqual({ error: 'busy' })

    first.outgoing.end(slow.subarray(4))
    expect(await first.answer).toBe(201)
    expect([201, 204]).toContain((await upload(server, alex, sha256(other), other)).status)
    expect(await listed(server, alex)).toEqual([sha256(slow), sha256(other)].sort())
  })

  test('one alone always has room, however little memory is set aside', async () => {
    const server = await bench({ uploadsHeld: 1 })
    const alex = await device(server)
    expect((await upload(server, alex, name, photo)).status).toBe(201)
    // And the room it took is given back.
    const next = Buffer.from('the one after')
    expect((await upload(server, alex, sha256(next), next)).status).toBe(201)
  })

  test('one that is broken off is the client\'s doing: it is not written down as a failure here', async () => {
    const lines: string[] = []
    const server = await bench({ log: (line) => void lines.push(line) })
    const alex = await device(server)
    const { outgoing, answer } = beginUpload(server, alex, name, photo)
    answer.catch(() => undefined)
    const answered = (): boolean => lines.some((line) => line.includes(`PUT /api/photos/${name} `))
    await sleep(50)
    outgoing.destroy()
    for (let tries = 0; tries < 200 && !answered(); tries += 1) await sleep(10)
    expect(lines.find((line) => line.includes(`PUT /api/photos/${name} `))).toContain(' 400 ')
    expect(lines.filter((line) => line.includes('failed'))).toEqual([])
    // The room it took in memory is given back, too: with none left, the next would wait.
    expect(await listed(server, alex)).toEqual([])
  })
})
