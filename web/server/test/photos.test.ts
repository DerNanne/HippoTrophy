import { readdir, readFile } from 'node:fs/promises'
import { join } from 'node:path'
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
