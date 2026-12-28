import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { strToU8, zipSync } from 'fflate'
import { describe, expect, test } from 'vitest'
import { parseBackup } from '../src/lib/backup'
import { unpack } from '../src/lib/bringing'
import type { SyncDocument } from '../src/lib/document'
import { everything, photosIn } from '../src/lib/exporting'
import { problemLine } from '../src/lib/problem'
import { bench, nobodyAsks, type Send } from './bench'
import { emptyDocument, merges, sample, withoutPhotos } from './documents'

/** Importing, exporting and merging exercises on the page, against the sync server itself. */

const exported = (name: string) => readFileSync(new URL(`../../../export/${name}`, import.meta.url), 'utf8')
const all = { exercises: true, workouts: true, templates: true }
const jpeg = (last: number) => new Uint8Array([0xff, 0xd8, 0xff, last])
const hashOf = (bytes: Uint8Array) => createHash('sha256').update(bytes).digest('hex')
const [climbing, machine] = [jpeg(1), jpeg(2)]
const file = parseBackup(exported('coverage-backup.json'))
/** The backup with its two photos, as somebody picks it. */
const backup = () => unpack(zipSync({ 'backup.json': strToU8(exported('coverage-backup.json')), 'photos/1.jpg': climbing, 'photos/2.jpg': machine }))
/** An account with a catalog and nothing else, as a new iPhone leaves it. */
const nothing = (): SyncDocument => ({ ...emptyDocument(), catalog: sample().catalog })
const workoutIds = file.workouts!.map((w) => w.id.toLowerCase()).sort()
const named = <T extends { name: string }>(table: Record<string, T>, name: string): T => Object.values(table).find((r) => r.name === name)!

/** Loses the answer to every write while `lost`: the server has it all the same. */
function losing(path = '/api/data') {
  const line = { lost: false }
  const through = (send: Send): Send => async (address, request) => {
    const response = await send(address, request)
    if (line.lost && request?.method === 'PUT' && new URL(address).pathname.startsWith(path)) throw new TypeError('gone')
    return response
  }
  return { line, through }
}

describe('an import', () => {
  test('is on the server for every device, photos first', async () => {
    const { page, phone, tab, shown } = await bench({ document: nothing() })
    const picked = await backup()
    expect(page.outlook(picked, all)!.added.workouts).toBe(workoutIds.length)
    expect(shown().workouts.size).toBe(0)
    expect(await page.bring(picked, all)).toBe(true)
    nobodyAsks(page)
    expect(tab.asked.at(-1)).toBe('PUT /api/data')
    expect(tab.asked.slice(0, -1).sort()).toEqual([climbing, machine].map((bytes) => `PUT /api/photos/${hashOf(bytes)}`).sort())
    const there = await phone.read()
    expect(Object.keys(there.workouts).sort()).toEqual(workoutIds)
    expect(named(there.exercises, 'Bouldering').photo!.hash).toBe(hashOf(climbing))
    expect(shown().workouts.size).toBe(workoutIds.length)
    // All there: nothing to bring any more, and nothing is written.
    tab.asked.length = 0
    expect(page.outlook(picked, all)!.changes).toBe(false)
    expect(await page.bring(picked, all)).toBe(true)
    expect(tab.asked).toEqual([])
  })

  test('gives an exercise that is in use the fields it lacks', async () => {
    const run = (id: string, fields: { key: string; label: string; type: string }[], numbers: number[]) => strToU8(JSON.stringify({
      formatVersion: file.formatVersion, exportedAt: '2026-12-20T10:00:00Z',
      exercises: [{ name: 'Lauf', category: 'Cardio', muscleGroupNames: [], secondaryMuscleGroupNames: [], tracksSets: false, sides: 'both', offersAssistance: false, fields }],
      workouts: [{
        id, name: 'Outside', date: '2026-12-20T08:00:00Z', notes: '',
        exercises: [{
          exercise: 'Lauf', notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off',
          sets: [{ side: 'both', done: true, values: fields.map((field, index) => ({ ...field, number: numbers[index] })) }],
        }],
      }],
    }))
    const { page, phone } = await bench({ document: nothing() })
    const [first, second] = ['5e1a0007-0000-4000-8000-000000000001', '5e1a0007-0000-4000-8000-000000000002']
    expect(await page.bring(await unpack(run(first!, [{ key: 'f1', label: 'Laps', type: 'number' }], [12])), all)).toBe(true)
    expect(await page.bring(await unpack(run(second!, [{ key: 'f1', label: 'Distance (km)', type: 'number' }], [5.2])), all)).toBe(true)
    const there = await phone.read()
    expect(Object.values(there.exercises).map(({ fields }) => fields.map(({ label }) => label))).toEqual([['Laps', 'Distance (km)']])
    const values = (id: string) => there.workouts[id]!.exercises[0]!.sets[0]!.values.flatMap(({ label, number }) => (number === undefined ? [] : [`${label} ${number}`]))
    expect([values(first!), values(second!)]).toEqual([['Laps 12'], ['Distance (km) 5.2']])
  })

  test('sends no photo the server has already', async () => {
    const { page, phone, tab, elsewhere } = await bench({ document: nothing() })
    const picked = await backup()
    await page.bring(picked, all)
    await phone.read()
    await elsewhere((document) => { delete document.workouts[workoutIds[0]!] })
    await page.comeBack()
    tab.asked.length = 0
    expect(await page.bring(picked, all)).toBe(true)
    expect(tab.asked).toEqual(['PUT /api/data'])
    expect(Object.keys((await phone.read()).workouts).sort()).toEqual(workoutIds)
  })

  test('adds to what another device wrote meanwhile, and asks nothing', async () => {
    const { page, phone, tab, elsewhere } = await bench({ document: nothing() })
    const picked = await backup()
    // The iPhone brought in one of the same workouts, and changed it; and it made an exercise of a name in the file.
    const [id] = workoutIds
    await elsewhere((document) => {
      document.workouts[id!] = { name: 'Theirs', date: '2026-09-01T10:00:00Z', notes: '', exercises: [] }
      document.stamps.workouts[id!] = '2026-09-01T10:00:00Z'
      document.exercises.theirs = { ...named(sample().exercises, 'Leg Extension'), restSeconds: 45 }
    })
    expect(await page.bring(picked, all)).toBe(true)
    nobodyAsks(page)
    expect(page.note).toBeUndefined()
    // Written twice, but every photo sent once.
    expect(tab.asked.filter((asked) => asked === 'PUT /api/data')).toHaveLength(2)
    expect(tab.asked.filter((asked) => asked.startsWith('PUT /api/photos/'))).toHaveLength(picked.photos.size)
    const there = await phone.read()
    expect(there.workouts[id!]!.name).toBe('Theirs')
    expect(Object.keys(there.workouts).sort()).toEqual(workoutIds)
    expect(Object.values(there.exercises).filter((e) => e.name === 'Leg Extension')).toEqual([there.exercises.theirs])
    expect(there.exercises.theirs!.restSeconds).toBe(45)
    expect(Object.values(there.workouts).flatMap((w) => w.exercises).some((e) => e.exercise.own === 'theirs')).toBe(true)
  })

  test.each([['the document', '/api/data'], ['a photo', '/api/photos']])('whose answer to %s got lost is there once when made again', async (_, path) => {
    const { line, through } = losing(path)
    const { page, phone, shown } = await bench({ document: nothing(), through })
    const picked = await backup()
    line.lost = true
    await expect(page.bring(picked, all)).rejects.toThrow('could not be reached')
    expect(shown().workouts.size).toBe(0)
    line.lost = false
    expect(await page.bring(picked, all)).toBe(true)
    const there = await phone.read()
    expect(Object.keys(there.workouts).sort()).toEqual(workoutIds)
    const names = [...Object.values(there.exercises), ...Object.values(there.gyms), ...Object.values(there.machines)].map((r) => r.name)
    expect(new Set(names).size).toBe(names.length)
  })

  test('for want of a session is made after signing in again', async () => {
    const { page, server, phone } = await bench({ document: nothing() })
    const picked = await backup()
    await server.app.accounts.setPassword('alex', 'another horse')
    expect(await page.bring(picked, all)).toBe(false)
    expect(page.signInAgain).toBe(true)
    expect(await page.signIn('alex', 'another horse')).toBeUndefined()
    expect(await page.bring(picked, all)).toBe(true)
    expect(phone).toBeDefined()
  })

  test('with a photo the server does not take says so and changes nothing', async () => {
    const { page, phone } = await bench({
      document: nothing(),
      through: (send) => (address, request) =>
        request?.method === 'PUT' && String(address).includes('/photos/') ? Promise.resolve(new Response('{}', { status: 413 })) : send(address, request),
    })
    const before = await phone.read()
    const error = await page.bring(await backup(), all).catch((error: unknown) => error)
    expect(problemLine(error)).toBe('A photo is larger than the server takes.')
    expect(await phone.read()).toEqual(before)
  })
})

describe('an export', () => {
  test('is a backup of what the page shows, with the photos from the server', async () => {
    const { page } = await bench({ document: nothing() })
    await page.bring(await backup(), all)
    const now = (await page.backup())!
    expect(now.workouts!.map((w) => w.id.toLowerCase()).sort()).toEqual(workoutIds)
    const photos = (await page.photos(photosIn(now, everything)))!
    expect([...photos.values()]).toEqual(expect.arrayContaining([climbing, machine]))
    expect(photosIn(now, { ...everything, exercises: false })).toHaveLength(1)
    expect(photosIn(now, { ...everything, photos: false })).toEqual([])
  })

  test('fails rather than leave out a photo', async () => {
    const { page } = await bench()
    await expect(page.photos([`photos/${'0'.repeat(64)}.jpg`])).rejects.toThrow('A photo is not on the server any more.')
  })

  test('can be of an earlier day, as it was after its last change', async () => {
    const clock = { now: new Date('2026-12-18T09:00:00Z') }
    const { page, phone, elsewhere } = await bench({ config: { now: () => clock.now } })
    expect(await page.days()).toEqual([])
    const [id] = Object.keys((await phone.read()).workouts)
    const renamed = (name: string) => elsewhere((document) => { document.workouts[id!]!.name = name })
    clock.now = new Date('2026-12-18T20:00:00Z')
    await renamed('In the evening')
    clock.now = new Date('2026-12-20T08:00:00Z')
    await renamed('Two days later')
    const [day, ...more] = (await page.days())!
    expect(more).toEqual([])
    expect(day).toMatchObject({ day: '2026-12-18', updatedAt: '2026-12-18T20:00:00.000Z' })
    const then = (await page.backup(day))!
    expect(then.exportedAt).toBe('2026-12-18T20:00:00Z')
    expect(then.workouts!.find((w) => w.id.toLowerCase() === id)!.name).toBe('In the evening')
    await expect(page.backup({ ...day!, day: '2026-12-19' })).rejects.toThrow('does not keep that day any more')
  })

  test('asks to sign in again', async () => {
    const { page, server } = await bench()
    await server.app.accounts.setPassword('alex', 'another horse')
    expect(await page.days()).toBeUndefined()
    expect(page.signInAgain).toBe(true)
    expect(await page.photos([`photos/${'0'.repeat(64)}.jpg`])).toBeUndefined()
    expect(await page.signIn('alex', 'another horse')).toBeUndefined()
    expect(await page.days()).toEqual([])
    expect(page.signInAgain).toBe(false)
  })
})

describe('exercises merged', () => {
  const { operation, exercises, workouts, templates } = merges().find((c) => c.source === 'Leg Extension')!
  const idIn = (document: SyncDocument, name: string) => Object.keys(document.exercises).find((id) => document.exercises[id]!.name === name)
  const { name } = operation.base

  test('are one on every device', async () => {
    const { page, phone, shown } = await bench()
    expect(await page.save([operation])).toBe(true)
    const there = await phone.read()
    expect(idIn(there, name)).toBeUndefined()
    const app = withoutPhotos({ ...sample(), exercises })
    expect(there.exercises).toEqual(app.exercises)
    expect(there.workouts).toEqual({ ...sample().workouts, ...workouts })
    expect(Object.keys(templates).length).toBeGreaterThan(0)
    for (const [id, template] of Object.entries(templates)) expect(there.templates[id]!.exercises).toEqual(template.exercises)
    expect([...shown().exercises.values()].map((e) => e.name)).not.toContain(name)
  })

  test('take along what another device logged meanwhile', async () => {
    const { page, phone, elsewhere } = await bench()
    const id = '00000000-0000-4000-8000-000000000001'
    let target: string | undefined
    await elsewhere((document) => {
      const source = idIn(document, name)
      target = idIn(document, operation.into.exercise.name)
      const entry = Object.values(document.workouts).flatMap((w) => w.exercises).find((e) => e.exercise.own === source)!
      document.workouts[id] = { name: 'Just now', date: '2026-12-20T10:00:00Z', notes: '', exercises: [{ ...entry, id: `${id.slice(0, -1)}2`, superset: undefined, machine: undefined, sets: [] }] }
      document.stamps.workouts[id] = '2027-06-01T08:00:00Z'
    })
    expect(await page.save([operation])).toBe(true)
    nobodyAsks(page)
    const there = await phone.read()
    expect(there.workouts[id]!.exercises[0]!.exercise).toEqual({ own: target })
    expect(idIn(there, name)).toBeUndefined()
  })

  test('are not when one of them was changed there: the page says so and stays', async () => {
    const { page, phone, elsewhere, shown } = await bench()
    await elsewhere((document) => {
      const target = document.exercises[idIn(document, operation.into.exercise.name)!]!
      target.fields = [...target.fields, { key: 'f99', label: 'Added', type: 'text' }]
    })
    const before = await phone.read()
    const error = await page.save([operation]).catch((error: unknown) => error)
    expect(problemLine(error)).toMatch(/was changed in the meantime\. .*Reload it/)
    expect(await phone.read()).toEqual(before)
    expect([...shown().exercises.values()].map((e) => e.name)).toContain(name)
  })

  test('are merged once when the answer got lost', async () => {
    const { line, through } = losing()
    const { page, phone } = await bench({ through })
    line.lost = true
    await expect(page.save([operation])).rejects.toThrow('could not be reached')
    line.lost = false
    const there = await phone.read()
    expect(await page.save([operation])).toBe(true)
    expect(await phone.read()).toEqual(there)
  })
})
