import { readdir, readFile, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { describe, expect, test } from 'vitest'
import { Queues } from '../src/queue.ts'
import { isBefore, refusal, Store, type Meta, type Step, type Write } from '../src/store.ts'
import { bench, datasetId, day, device, document, folder, read, sha256, tag, write } from './helpers.ts'

const account = 'a1b2c3d4-0000-4000-8000-00000000000a'

/** A store on a folder, as a server that has just started has one. */
function storeOn(root: string, clock: { now: Date }, interrupt?: (step: Step) => void, log: (line: string) => void = () => undefined): Store {
  return new Store(root, new Queues(), () => clock.now, 14, log, interrupt)
}

async function currentOf(store: Store): Promise<{ meta: Meta; bytes: Buffer }> {
  const { meta, file } = await store.document(account)
  if (!file) throw new Error('There is no document.')
  try {
    return { meta, bytes: await file.readFile() }
  } finally {
    await file.close()
  }
}

describe('what stands in the way of a write', () => {
  const meta: Meta = {
    version: 1,
    datasetId: 'here',
    rev: 4,
    etag: '4-0a0b0c0d',
    syncFormat: 3,
    updatedAt: '2026-03-02T10:00:00.000Z',
    currentFile: '4-0a0b0c0d.json.gz',
    size: 10,
    photoHashes: [],
  }
  const nothingYet: Meta = { ...meta, rev: 0, etag: null, syncFormat: null, updatedAt: null, currentFile: null, size: null }
  const onCurrent = { datasetId: 'here', syncFormat: 3, precondition: { ifMatch: '4-0a0b0c0d' } } as const

  test('nothing, when it is for this dataset, in no older format, built on what is current', () => {
    expect(refusal(meta, onCurrent)).toBeUndefined()
    expect(refusal(meta, { ...onCurrent, syncFormat: 4 })).toBeUndefined()
    expect(refusal(nothingYet, { datasetId: 'here', syncFormat: 3, precondition: { ifNoneMatch: '*' } })).toBeUndefined()
  })

  test('another dataset, whatever else is right or wrong', () => {
    expect(refusal(meta, { ...onCurrent, datasetId: 'elsewhere' })).toBe('datasetChanged')
    expect(refusal(meta, { datasetId: 'elsewhere', syncFormat: 2, precondition: { ifMatch: '1-0a0b0c0d' } })).toBe('datasetChanged')
  })

  test('an older format, before the revision is looked at', () => {
    expect(refusal(meta, { ...onCurrent, syncFormat: 2 })).toBe('formatTooOld')
    expect(refusal(meta, { datasetId: 'here', syncFormat: 2, precondition: { ifMatch: '1-0a0b0c0d' } })).toBe('formatTooOld')
  })

  test('another revision, or a first write where there is one, or a later write where there is none', () => {
    expect(refusal(meta, { ...onCurrent, precondition: { ifMatch: '3-0a0b0c0d' } })).toBe('preconditionFailed')
    // The same number with other bytes is another revision: a restored volume.
    expect(refusal(meta, { ...onCurrent, precondition: { ifMatch: '4-ffffffff' } })).toBe('preconditionFailed')
    expect(refusal(meta, { ...onCurrent, precondition: { ifNoneMatch: '*' } })).toBe('preconditionFailed')
    expect(refusal(nothingYet, onCurrent)).toBe('preconditionFailed')
  })
})

describe('a write cut off', () => {
  const steps: Array<{ step: Step; when: string; taken: boolean }> = [
    { step: 'revision', when: 'once the new bytes are down', taken: false },
    { step: 'day', when: 'once the day before is kept', taken: false },
    { step: 'switch', when: 'once meta.json has moved over', taken: true },
  ]

  for (const { step, when, taken } of steps) {
    test(`${when} leaves ${taken ? 'the new' : 'the old'} document whole, and the next write clears up`, async () => {
      const root = await folder()
      const clock = { now: new Date('2026-03-02T10:00:00Z') }
      const one = document('one')
      const two = document('two')
      const three = document('three')

      const before = storeOn(root, clock)
      const datasetId = (await before.meta(account)).datasetId
      const first: Write = { datasetId, syncFormat: 3, precondition: { ifNoneMatch: '*' }, photos: [], document: one }
      expect((await before.write(account, first)).kind).toBe('stored')
      const onOne = `1-${sha256(one).slice(0, 8)}`
      const second: Write = { datasetId, syncFormat: 3, precondition: { ifMatch: onOne }, photos: [], document: two }

      // The next day, so that the day before is kept on the way.
      clock.now = new Date('2026-03-03T08:00:00Z')
      const cut = storeOn(root, clock, (at) => {
        if (at === step) throw new Error('the power went')
      })
      await expect(cut.write(account, second)).rejects.toThrow('the power went')

      // A server starting on what that left.
      const after = storeOn(root, clock)
      const found = await currentOf(after)
      expect(found.bytes.equals(taken ? two : one)).toBe(true)
      expect(found.meta.etag).toBe(`${found.meta.rev}-${sha256(found.bytes).slice(0, 8)}`)
      expect(found.meta.rev).toBe(taken ? 2 : 1)

      // The client never heard and sends the same write again.
      const again = await after.write(account, second)
      expect(again.kind).toBe(taken ? 'preconditionFailed' : 'stored')
      expect((await currentOf(after)).bytes.equals(two)).toBe(true)

      // One more write, and the folder holds what it should and nothing else.
      const onTwo = `2-${sha256(two).slice(0, 8)}`
      const third: Write = { datasetId, syncFormat: 3, precondition: { ifMatch: onTwo }, photos: [], document: three }
      const last = await after.write(account, third)
      expect(last.kind).toBe('stored')
      expect(await readdir(join(after.folder(account), 'revisions'))).toEqual([last.meta.currentFile])
      expect((await readdir(join(after.folder(account), 'history'))).sort()).toEqual(['2026-03-02.json.gz', '2026-03-02.meta.json'])
      const kept = await after.day(account, '2026-03-02')
      expect(kept?.entry).toMatchObject({ day: '2026-03-02', rev: 1, etag: onOne })
      expect((await kept?.file.readFile())?.equals(one)).toBe(true)
      await kept?.file.close()
    })
  }

  test('a file half written beside meta.json is not what is read', async () => {
    const root = await folder()
    const clock = { now: new Date('2026-03-02T10:00:00Z') }
    const store = storeOn(root, clock)
    const datasetId = (await store.meta(account)).datasetId
    const one = document('one')
    await store.write(account, { datasetId, syncFormat: 3, precondition: { ifNoneMatch: '*' }, photos: [], document: one })
    await writeFile(join(store.folder(account), 'meta.json.tmp'), '{"version":1,"rev":9')
    await writeFile(join(store.folder(account), 'revisions', '2-0a0b0c0d.json.gz.tmp'), 'half')

    const after = storeOn(root, clock)
    const found = await currentOf(after)
    expect(found.meta.rev).toBe(1)
    expect(found.bytes.equals(one)).toBe(true)
  })

  test('a folder with a document and no meta.json is not begun anew', async () => {
    const root = await folder()
    const clock = { now: new Date('2026-03-02T10:00:00Z') }
    const store = storeOn(root, clock)
    const datasetId = (await store.meta(account)).datasetId
    await store.write(account, { datasetId, syncFormat: 3, precondition: { ifNoneMatch: '*' }, photos: [], document: document('one') })
    const meta = join(store.folder(account), 'meta.json')
    const { unlink } = await import('node:fs/promises')
    await unlink(meta)

    await expect(storeOn(root, clock).meta(account)).rejects.toThrow('holds a document but no meta.json')
    expect(await readdir(join(store.folder(account), 'revisions'))).toHaveLength(1)
  })
})

describe('reading while it is written', () => {
  test('every answer is one whole document with its own tag', async () => {
    const server = await bench()
    const alex = await device(server)
    const id = await datasetId(server, alex)
    const documents = Array.from({ length: 25 }, (_, index) => document(`state ${index} `.repeat(400 + index)))
    let writing = true

    const writer = (async () => {
      let on: string | null = null
      for (const [index, bytes] of documents.entries()) {
        const response = await write(server, alex, bytes, on, { datasetId: id })
        expect(response.status).toBe(index === 0 ? 201 : 200)
        on = response.headers.get('etag')
      }
      writing = false
    })()

    const seen = new Set<string>()
    const reader = async (): Promise<void> => {
      while (writing) {
        const { response, bytes } = await read(server, alex)
        if (response.status === 204) continue
        expect(response.status).toBe(200)
        const etag = response.headers.get('etag') ?? ''
        expect(etag.slice(1, -1).split('-')[1]).toBe(sha256(bytes).slice(0, 8))
        expect(response.headers.get('content-length')).toBe(String(bytes.length))
        seen.add(etag)
      }
    }
    await Promise.all([writer, reader(), reader(), reader()])

    expect(seen.size).toBeGreaterThan(1)
    const last = documents.at(-1) ?? Buffer.alloc(0)
    expect((await read(server, alex)).response.headers.get('etag')).toBe(tag(documents.length, last))
  })
})

describe('the days kept, on the volume', () => {
  test('a day is kept with the photos its document named', async () => {
    const server = await bench()
    const alex = await device(server)
    const photo = Buffer.from('a photo of a machine')
    const name = sha256(photo)
    await fetch(`${server.url}/api/photos/${name}`, { method: 'PUT', headers: alex, body: photo })
    const one = document('one')
    await write(server, alex, one, null, { photos: [name] })
    server.later(day)
    await write(server, alex, document('two'), tag(1, one))

    const [id] = await readdir(join(server.folder, 'accounts'))
    const kept = JSON.parse(await readFile(join(server.folder, 'accounts', id ?? '', 'history', '2026-03-02.meta.json'), 'utf8')) as {
      photoHashes: string[]
    }
    expect(kept.photoHashes).toEqual([name])
  })
})

describe('clearing up after a write', () => {
  test('takes the revisions before the current one and what is no revision, and nothing else', () => {
    expect(isBefore('6-0a0b0c0d.json.gz', 7)).toBe(true)
    expect(isBefore('7-0a0b0c0d.json.gz.tmp', 7)).toBe(true)
    expect(isBefore('notes.txt', 7)).toBe(true)
    expect(isBefore('7-0a0b0c0d.json.gz', 7)).toBe(false)
    expect(isBefore('8-0a0b0c0d.json.gz', 7)).toBe(false)
    expect(isBefore('10-0a0b0c0d.json.gz', 9)).toBe(false)
  })

  test('a revision of the same number from elsewhere is left alone, in case a second server wrote it; the next write takes it', async () => {
    const root = await folder()
    const clock = { now: new Date('2026-03-02T10:00:00Z') }
    const store = storeOn(root, clock)
    const datasetId = (await store.meta(account)).datasetId
    const one = document('one')
    const revisions = join(store.folder(account), 'revisions')
    const first = await store.write(account, { datasetId, syncFormat: 3, precondition: { ifNoneMatch: '*' }, photos: [], document: one })
    const theirs = '2-0a0b0c0d.json.gz'
    await writeFile(join(revisions, theirs), 'what another server wrote as its second')

    const onOne = `1-${sha256(one).slice(0, 8)}`
    const second = await store.write(account, { datasetId, syncFormat: 3, precondition: { ifMatch: onOne }, photos: [], document: document('two') })
    expect((await readdir(revisions)).sort()).toEqual([theirs, second.meta.currentFile].sort())
    expect(first.meta.currentFile).not.toBe(second.meta.currentFile)

    const third = await store.write(account, {
      datasetId,
      syncFormat: 3,
      precondition: { ifMatch: second.meta.etag ?? '' },
      photos: [],
      document: document('three'),
    })
    expect(await readdir(revisions)).toEqual([third.meta.currentFile])
  })

  test('that fails does not make a failure of the write: it stands, and the trouble is written down', async () => {
    const root = await folder()
    const clock = { now: new Date('2026-03-02T10:00:00Z') }
    const lines: string[] = []
    const store = storeOn(root, clock, undefined, (line) => void lines.push(line))
    const datasetId = (await store.meta(account)).datasetId
    // Where the days are kept there is a file: looking through them fails.
    await writeFile(join(store.folder(account), 'history'), 'in the way')
    const one = document('one')
    const outcome = await store.write(account, { datasetId, syncFormat: 3, precondition: { ifNoneMatch: '*' }, photos: [], document: one })
    expect(outcome.kind).toBe('stored')
    expect((await currentOf(store)).bytes.equals(one)).toBe(true)
    expect(lines).toHaveLength(1)
    expect(lines[0]).toContain('Could not clear up')
    await rm(join(store.folder(account), 'history'))
  })
})
