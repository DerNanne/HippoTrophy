import { describe, expect, test } from 'vitest'
import { EditError } from '../src/lib/applying'
import type { Choice, Clash } from '../src/lib/clashes'
import type { SyncDocument } from '../src/lib/document'
import { newTemplate, newWorkout } from '../src/lib/editing'
import { newExercise } from '../src/lib/exercises'
import { stateOf } from '../src/lib/inbox'
import { Page } from '../src/lib/page.svelte'
import { problemLine } from '../src/lib/problem'
import { Server } from '../src/lib/server'
import type { SyncExercise, SyncOperation, SyncTemplate, SyncWorkout } from '../src/lib/sync'
import { sample, withoutPhotos } from './documents'
import { browser, syncServer } from './syncServer'

/** A save on the page, against the sync server itself, with an iPhone that writes in between. */

type Send = ReturnType<typeof browser>['send']

async function bench({ document = withoutPhotos(sample()), through = (send: Send): Send => send, config = {} as Parameters<typeof syncServer>[0] } = {}) {
  const server = await syncServer(config)
  const phone = await server.iPhone()
  await phone.write(document)
  const tab = browser(server.origin)
  const state = { dirty: false }
  const page = new Page(new Server(server.origin, through(tab.send)), () => Promise.reject(new Error('looked for a backup')), () => state.dirty)
  await page.refresh()
  expect(await page.signIn('alex', server.password)).toBeUndefined()
  tab.asked.length = 0
  /** What another device does to what is on the server. */
  const elsewhere = async (change: (document: SyncDocument) => void) => {
    const next = await phone.read()
    change(next)
    await phone.write(next)
  }
  /** What the page shows, as its editors have it. */
  const shown = () => stateOf(page.data!.file)
  const writes = () => tab.asked.filter((line) => line === 'PUT /api/data').length
  return { server, phone, tab, page, state, elsewhere, shown, writes }
}

const nobodyAsks = (page: Page) => expect(page.question).toBeUndefined()

/** Saves, and answers the question that comes, once. */
async function answering(page: Page, operations: SyncOperation[], choice: Choice | undefined): Promise<{ saved: boolean; clashes: Clash[] }> {
  const saving = page.save(operations)
  let clashes: Clash[] = []
  while (clashes.length === 0) {
    await new Promise((resolve) => setTimeout(resolve, 1))
    if (page.question) clashes = page.question.clashes
  }
  page.question!.answer(choice)
  const saved = await saving
  nobodyAsks(page)
  return { saved, clashes }
}

const byName = <T extends { name: string }>(table: Map<string, T>, name: string): T => [...table.values()].find((r) => r.name === name)!
const put = (base: SyncWorkout, change: Partial<SyncWorkout>): SyncOperation => ({ op: 'putWorkout', workout: { ...base, ...change }, base })
const key = (id: string) => id.toLowerCase()
const later = '2027-06-01T08:00:00Z'

describe('a save', () => {
  test('is on the server, and on the page without loading it again', async () => {
    const { page, phone, shown, tab } = await bench()
    const before = await phone.read()
    const base = byName(shown().workouts, 'Push A')
    expect(await page.save([put(base, { notes: 'Went well' })])).toBe(true)
    expect(tab.asked).toEqual(['PUT /api/data'])
    const after = await phone.read()
    expect(after.workouts).toEqual({ ...before.workouts, [key(base.id)]: { ...before.workouts[key(base.id)], notes: 'Went well' } })
    expect(byName(shown().workouts, 'Push A').notes).toBe('Went well')
    expect(page.data!.synced!.changedAt).toBe(after.stamps.workouts[key(base.id)])
    // The page knows the revision it wrote: coming back finds nothing new, and the next save goes straight through.
    const data = page.data
    await page.comeBack()
    expect(page.data).toBe(data)
    tab.asked.length = 0
    expect(await page.save([put(byName(shown().workouts, 'Push A'), { notes: 'Went very well' })])).toBe(true)
    expect(tab.asked).toEqual(['PUT /api/data'])
  })

  test('takes everything there is to change', async () => {
    const { page, phone, shown } = await bench()
    const workout = { ...newWorkout(), name: 'Beach' }
    const template = newTemplate('Arms')
    const exercise: SyncExercise = newExercise('Sandbag Carry')
    const gym = shown().gyms.values().next().value!
    const machine = shown().machines.values().next().value!
    for (const operation of [
      { op: 'putWorkout', workout }, { op: 'putTemplate', template }, { op: 'putExercise', exercise },
      { op: 'putGym', gym: { name: 'Beach', machines: [] } }, { op: 'putMachine', machine: { name: 'Sled' } },
      { op: 'deleteGym', base: gym }, { op: 'deleteMachine', base: machine },
    ] satisfies SyncOperation[]) expect(await page.save([operation])).toBe(true)
    const after = await phone.read()
    expect(after.workouts[key(workout.id)]).toMatchObject({ name: 'Beach' })
    expect(after.templateOrder[0]).toBe(key(template.id))
    expect(Object.values(after.exercises).map((e) => e.name)).toContain('Sandbag Carry')
    expect(Object.values(after.gyms).map((g) => g.name)).toContain('Beach')
    expect(Object.values(after.gyms).map((g) => g.name)).not.toContain(gym.name)
    // Nothing points at what is gone.
    const sessions = [...Object.values(after.workouts), ...Object.values(after.templates)]
    expect(sessions.filter((s) => s.gym && !after.gyms[s.gym])).toEqual([])
    expect(sessions.flatMap((s) => s.exercises).filter((e) => e.machine && !after.machines[e.machine])).toEqual([])
    expect(Object.values(after.gyms).flatMap((g) => g.machines).filter((m) => !after.machines[m])).toEqual([])
  })

  test('two made one after the other under one name are two', async () => {
    const { page, shown } = await bench()
    const beach = { name: 'Beach', machines: [] }
    await page.save([{ op: 'putGym', gym: beach }])
    await page.save([{ op: 'putGym', gym: { ...beach, name: 'Lake' }, base: beach }])
    await page.save([{ op: 'putGym', gym: beach }])
    expect([...shown().gyms.values()].map((g) => g.name)).toEqual(expect.arrayContaining(['Beach', 'Lake']))
  })

  test('names the photos of the document, so the server keeps them', async () => {
    const document = withoutPhotos(sample())
    const { page, phone, shown } = await bench({ document })
    const bytes = new Uint8Array([0xff, 0xd8, 0xff, 7])
    const hash = await phone.addPhoto(bytes)
    const next = await phone.read()
    const [id] = Object.keys(next.machines)
    next.machines[id!]!.photo = { hash }
    await phone.write(next)
    await page.comeBack()
    expect(await page.save([put(byName(shown().workouts, 'Push A'), { notes: 'x' })])).toBe(true)
    expect((await phone.read()).machines[id!]!.photo).toEqual({ hash })
    // One the server does not have would be refused, not lost silently.
    const missing = await phone.read()
    missing.machines[id!]!.photo = { hash: '0'.repeat(64) }
    await phone.write(missing)
    await page.comeBack()
    await expect(page.save([put(byName(shown().workouts, 'Push A'), { notes: 'y' })])).rejects.toThrow('422')
  })

  test('that changes nothing writes nothing', async () => {
    const { page, shown, writes } = await bench()
    expect(await page.save([put(byName(shown().workouts, 'Push A'), {})])).toBe(true)
    expect(writes()).toBe(0)
  })
})

describe('when another device wrote first', () => {
  test('something else, both are there and nobody is asked', async () => {
    const { page, phone, shown, elsewhere, tab } = await bench()
    const base = byName(shown().workouts, 'Push A')
    const other = byName(shown().templates, 'Blank')
    await elsewhere((document) => {
      document.templates[key(other.id)]!.name = 'Filled'
      document.stamps.templates[key(other.id)] = later
    })
    expect(await page.save([put(base, { notes: 'Went well' })])).toBe(true)
    expect(tab.asked).toEqual(['PUT /api/data', 'GET /api/data', 'PUT /api/data'])
    const after = await phone.read()
    expect(after.templates[key(other.id)]!.name).toBe('Filled')
    expect(after.workouts[key(base.id)]!.notes).toBe('Went well')
    expect(byName(shown().templates, 'Filled')).toBeDefined()
  })

  /** Both changed `Push A`: the iPhone its name, the page its notes. */
  async function clashing(choice: Choice | undefined) {
    const all = await bench()
    const base = byName(all.shown().workouts, 'Push A')
    await all.elsewhere((document) => {
      document.workouts[key(base.id)]!.name = 'Push, heavy'
      document.stamps.workouts[key(base.id)] = later
    })
    const answered = await answering(all.page, [put(base, { notes: 'Went well' })], choice)
    return { ...all, base, ...answered, after: (await all.phone.read()).workouts[key(base.id)]! }
  }

  test('the same record, somebody has to say which one stays: mine', async () => {
    const { saved, clashes, after, shown, base } = await clashing('mine')
    expect(clashes).toEqual([{ record: `workouts/${key(base.id)}`, title: expect.stringMatching(/^Push A of /), here: ['notes'], there: ['name'] }])
    expect(saved).toBe(true)
    expect(after).toMatchObject({ name: 'Push A', notes: 'Went well' })
    expect(byName(shown().workouts, 'Push A').notes).toBe('Went well')
  })

  test('theirs', async () => {
    const { saved, after, shown, writes } = await clashing('theirs')
    expect(saved).toBe(true)
    expect(after).toMatchObject({ name: 'Push, heavy' })
    expect(after.notes).not.toBe('Went well')
    expect(byName(shown().workouts, 'Push, heavy')).toBeDefined()
    // There was nothing left to write.
    expect(writes()).toBe(1)
  })

  test('or neither: nothing is saved, and the page is as it was', async () => {
    const { saved, after, shown, writes, page, base } = await clashing(undefined)
    expect(saved).toBe(false)
    expect(after).toMatchObject({ name: 'Push, heavy' })
    expect(byName(shown().workouts, 'Push A').notes).toBe(base.notes)
    expect(writes()).toBe(1)
    // Saved again, it asks again.
    expect((await answering(page, [put(base, { notes: 'Went well' })], 'mine')).saved).toBe(true)
  })

  test('mine is never older than theirs, whatever this clock says', async () => {
    const { base, phone } = await clashing('mine')
    expect((await phone.read()).stamps.workouts[key(base.id)]).toBe(later)
  })

  test('and deleted what is changed here', async () => {
    for (const choice of ['mine', 'theirs'] as const) {
      const { page, phone, shown, elsewhere } = await bench()
      const base = byName(shown().workouts, 'Push A')
      await elsewhere((document) => {
        delete document.workouts[key(base.id)]
        delete document.stamps.workouts[key(base.id)]
        delete document.measurements[key(base.id)]
        delete document.stamps.measurements[key(base.id)]
      })
      const { clashes } = await answering(page, [put(base, { notes: 'Went well' })], choice)
      expect(clashes).toMatchObject([{ deleted: 'there', here: ['notes'], there: [] }])
      const after = (await phone.read()).workouts[key(base.id)]
      if (choice === 'mine') expect(after).toMatchObject({ notes: 'Went well' })
      else expect(after).toBeUndefined()
      expect(shown().workouts.has(base.id)).toBe(choice === 'mine')
    }
  })

  test('and changed what is deleted here', async () => {
    for (const choice of ['mine', 'theirs'] as const) {
      const { page, phone, shown, elsewhere } = await bench()
      const base = byName(shown().workouts, 'Push A')
      await elsewhere((document) => {
        document.workouts[key(base.id)]!.notes = 'From the iPhone'
        document.stamps.workouts[key(base.id)] = later
      })
      const { clashes } = await answering(page, [{ op: 'deleteWorkout', id: base.id, base }], choice)
      expect(clashes).toMatchObject([{ deleted: 'here' }])
      const after = await phone.read()
      expect(after.workouts[key(base.id)]?.notes).toBe(choice === 'mine' ? undefined : 'From the iPhone')
      expect(key(base.id) in after.measurements).toBe(choice === 'theirs')
    }
  })

  test('twice, it asks twice', async () => {
    const { page, phone, shown, elsewhere } = await bench()
    const base = byName(shown().workouts, 'Push A')
    const rename = (name: string) => elsewhere((document) => {
      document.workouts[key(base.id)]!.name = name
      document.stamps.workouts[key(base.id)] = later
    })
    await rename('One')
    const saving = page.save([put(base, { notes: 'Went well' })])
    const next = async (seen?: object) => {
      while (!page.question || page.question === seen) await new Promise((resolve) => setTimeout(resolve, 1))
      return page.question
    }
    const first = await next()
    await rename('Two')
    first.answer('mine')
    const second = await next(first)
    second.answer('mine')
    expect(await saving).toBe(true)
    expect((await phone.read()).workouts[key(base.id)]).toMatchObject({ name: 'Push A', notes: 'Went well' })
  })

  test('the order of the shelf, the one given here stands and nobody is asked', async () => {
    const { page, phone, shown, elsewhere } = await bench()
    const before = await phone.read()
    const reversed = [...before.templateOrder].reverse()
    await elsewhere((document) => {
      document.templateOrder = [...document.templateOrder.slice(0, -2), ...document.templateOrder.slice(-2).reverse()]
      document.stamps.templateOrder = later
    })
    const deleted = shown().order.filter((id) => !before.templateOrder.includes(key(id)))
    const ids = [...reversed.map((id) => id.toUpperCase()), ...deleted]
    expect(await page.save([{ op: 'orderTemplates', ids }])).toBe(true)
    const wanted = (await phone.read()).templateOrder
    // Three are left on the shelf, so theirs, the old one and this one differ.
    expect(wanted).toEqual(reversed.filter((id) => wanted.includes(id)))
    expect(wanted).toHaveLength(3)
  })

  test('a template made here does not take their new order back', async () => {
    const { page, phone, elsewhere } = await bench()
    let theirs: string[] = []
    await elsewhere((document) => {
      theirs = document.templateOrder = [...document.templateOrder].reverse()
      document.stamps.templateOrder = later
    })
    const template = newTemplate('Arms')
    expect(await page.save([{ op: 'putTemplate', template }])).toBe(true)
    const after = (await phone.read()).templateOrder
    expect(after).toEqual([key(template.id), ...theirs.filter((id) => after.includes(id))])
    expect(after.length).toBeGreaterThan(2)
  })

  test('over and over, it gives up and says so', async () => {
    let write: (() => Promise<void>) | undefined
    const all = await bench({
      through: (send) => async (address, request) => {
        if (request?.method === 'PUT') await write?.()
        return send(address, request)
      },
    })
    let count = 0
    const blank = byName(all.shown().templates, 'Blank')
    write = () => all.elsewhere((document) => {
      document.templates[key(blank.id)]!.notes = String(++count)
      document.stamps.templates[key(blank.id)] = later
    })
    const base = byName(all.shown().workouts, 'Push A')
    await expect(all.page.save([put(base, { notes: 'Went well' })])).rejects.toThrow('Other devices are writing')
    expect(count).toBe(6)
    write = undefined
    expect(await all.page.save([put(base, { notes: 'Went well' })])).toBe(true)
  })

  test('sets with an exercise whose fields change here, the change is refused', async () => {
    const { page, phone, shown, elsewhere } = await bench()
    await page.save([{ op: 'putExercise', exercise: newExercise('Sandbag Carry') }])
    const base = byName(shown().exercises, 'Sandbag Carry')
    await elsewhere((document) => {
      const id = Object.entries(document.exercises).find(([, e]) => e.name === 'Sandbag Carry')![0]
      const workout = Object.values(document.workouts)[0]!
      workout.exercises.push({ id: 'aaaaaaaa-0000-4000-8000-000000000001', exercise: { own: id }, notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off', sets: [] })
    })
    const fewer: SyncExercise = { ...base, fields: base.fields.slice(0, 1) }
    await expect(page.save([{ op: 'putExercise', exercise: fewer, base }])).rejects.toThrow(EditError)
    expect(Object.values((await phone.read()).exercises).find((e) => e.name === 'Sandbag Carry')!.fields).toHaveLength(2)
    // What does not touch the fields goes through.
    expect(await page.save([{ op: 'putExercise', exercise: { ...base, restSeconds: 30 }, base }])).toBe(true)
  })

  test('an exercise of the same name that logs something else, both stay and it says so', async () => {
    const { page, phone, elsewhere } = await bench()
    await elsewhere((document) => {
      document.exercises['ffffffff-0000-4000-8000-000000000001'] = { ...newExercise('Sandbag Carry'), fields: [{ key: 'f1', label: 'Distance', type: 'number' }] }
    })
    expect(await page.save([{ op: 'putExercise', exercise: newExercise('Sandbag Carry') }])).toBe(true)
    expect(Object.values((await phone.read()).exercises).map((e) => e.name).filter((n) => n.startsWith('Sandbag')).sort()).toEqual(['Sandbag Carry', 'Sandbag Carry 2'])
    expect(page.note).toContain('Sandbag Carry 2')
  })
})

describe('when it does not get through', () => {
  /** The server takes the write, and its answer never arrives. */
  async function losing() {
    const line = { lost: false }
    const all = await bench({
      through: (send) => async (address, request) => {
        const response = await send(address, request)
        if (line.lost && request?.method === 'PUT') throw new TypeError('gone')
        return response
      },
    })
    return { ...all, line }
  }

  test.each<[string, SyncOperation]>([
    ['a workout', { op: 'putWorkout', workout: { ...newWorkout(), name: 'Beach' } }],
    ['a gym', { op: 'putGym', gym: { name: 'Beach', machines: [] } }],
    ['an exercise', { op: 'putExercise', exercise: newExercise('Beach') }],
  ])('an answer that was lost costs nothing: %s saved again is there once', async (_, operation) => {
    const { page, phone, line, writes, shown } = await losing()
    line.lost = true
    await expect(page.save([operation])).rejects.toThrow('could not be reached')
    line.lost = false
    const there = await phone.read()
    expect(await page.save([operation])).toBe(true)
    expect(writes()).toBe(2)
    expect(await phone.read()).toEqual(there)
    const { workouts, gyms, exercises } = shown()
    expect([...workouts.values(), ...gyms.values(), ...exercises.values()].filter((r) => r.name === 'Beach')).toHaveLength(1)
  })

  test('the page stays as it is and says why', async () => {
    const { page, server, shown } = await bench()
    const before = page.data
    const base = byName(shown().workouts, 'Push A')
    await server.stop()
    const error = await page.save([put(base, { notes: 'x' })]).catch((e: unknown) => e)
    expect(problemLine(error)).toBe('The server could not be reached. Check whether you are in a network that leads there, then reload.')
    expect(page.data).toBe(before)
    expect(page).toMatchObject({ loading: false, asksToSignIn: false, signInAgain: false })
  })

  test.each([
    [503, '{"error":"busy"}', 'The server has a lot to do right now. Save again in a moment.'],
    [413, '{}', 'This is more data than the server takes.'],
    [409, '{"error":"format_too_old"}', 'Another device writes a newer format now. Update HippoTrophy Web to go on writing.'],
    [403, '{}', /reverse proxy/],
    [500, '', 'The server answered with error 500.'],
  ])('%i says what it means', async (status, body, message) => {
    const { page, shown } = await bench({
      through: (send) => async (address, request) => (request?.method === 'PUT' ? new Response(body, { status }) : send(address, request)),
    })
    const error = await page.save([put(byName(shown().workouts, 'Push A'), { notes: 'x' })]).catch((e: unknown) => e)
    expect(problemLine(error)).toMatch(message)
  })

  test('for want of a session, one signs in again and nothing typed is lost', async () => {
    const { page, server, phone, shown, state } = await bench()
    const base = byName(shown().workouts, 'Push A')
    const before = page.data
    state.dirty = true
    await server.app.accounts.setPassword('alex', 'another horse')
    expect(await page.save([put(base, { notes: 'x' })])).toBe(false)
    expect(page).toMatchObject({ signInAgain: true, asksToSignIn: false, user: 'alex' })
    expect(await page.signIn('alex', 'wrong')).toBe('The server did not accept the user name or password.')
    expect(page.signInAgain).toBe(true)
    // Saved without signing in, the question for the password comes anew: it may be out of sight.
    const again = page.save([put(base, { notes: 'x' })])
    expect(page.signInAgain).toBe(false)
    expect(await again).toBe(false)
    expect(page.signInAgain).toBe(true)
    expect(await page.signIn('alex', 'another horse')).toBeUndefined()
    expect(page.signInAgain).toBe(false)
    expect(page.data).toBe(before)
    expect(await page.save([put(base, { notes: 'x' })])).toBe(true)
    expect(phone).toBeDefined()
  })

  test('and is told when the browser does not keep the new session', async () => {
    const line = { forgets: false }
    const { page, server, shown } = await bench({
      through: (send) => async (address, request) =>
        line.forgets && String(address).endsWith('/api/session') && request?.method !== 'POST' ? new Response('', { status: 401 }) : send(address, request),
    })
    await server.app.accounts.setPassword('alex', 'another horse')
    expect(await page.save([put(byName(shown().workouts, 'Push A'), { notes: 'x' })])).toBe(false)
    line.forgets = true
    expect(await page.signIn('alex', 'another horse')).toMatch(/did not keep it/)
    expect(page.signInAgain).toBe(true)
  })

  test('a server set up anew between two tries is not written to', async () => {
    const line = { anew: false }
    const { page, shown, writes } = await bench({
      through: (send) => async (address, request) => {
        const response = await send(address, request)
        if (!line.anew || !String(address).endsWith('/api/data')) return response
        if (request?.method === 'PUT') return new Response('{}', { status: 412 })
        const headers = new Headers(response.headers)
        headers.set('X-Dataset-Id', 'another')
        return new Response(await response.arrayBuffer(), { status: response.status, headers })
      },
    })
    line.anew = true
    await expect(page.save([put(byName(shown().workouts, 'Push A'), { notes: 'x' })])).rejects.toThrow('The server has other data now')
    expect(writes()).toBe(1)
  })

  test('nothing of one person is written to another one’s data', async () => {
    const { page, server, tab, shown } = await bench()
    await server.app.accounts.add('sam', server.password)
    const sam = await server.iPhone('sam')
    await sam.write(withoutPhotos(sample()))
    const theirs = await sam.read()
    // Signed in as somebody else in another tab: the cookie is the browser's, not the page's.
    await new Server(server.origin, tab.send).signIn('sam', server.password)
    const error = await page.save([put(byName(shown().workouts, 'Push A'), { notes: 'x' })]).catch((e: unknown) => e)
    expect(problemLine(error)).toMatch(/^The server has other data now/)
    expect(await sam.read()).toEqual(theirs)
  })
})

describe('a planned workout nobody trained', () => {
  const day = (offset: number) => {
    const date = new Date()
    date.setDate(date.getDate() + offset)
    return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`
  }
  const planned = () => {
    const document = withoutPhotos(sample())
    const [id] = Object.entries(document.templates).find(([, t]) => t.plannedFor && !t.deletedAt)!
    document.templates[id]!.plannedFor = day(-8)
    return { document, id }
  }

  test('is in Recently Deleted once its week is over, without a write', async () => {
    const { document, id } = planned()
    const { page, shown, writes } = await bench({ document })
    expect(shown().templates.get(id.toUpperCase())!.deletedAt).toBe(`${day(-1)}T12:00:00Z`)
    await page.comeBack()
    expect(await page.save([{ op: 'orderTemplates', ids: shown().order }])).toBe(true)
    expect(writes()).toBe(0)
  })

  test('and goes there on the server with the next save, as nobody’s change', async () => {
    const { document, id } = planned()
    const { page, phone, shown } = await bench({ document })
    const stamp = document.stamps.templates[id]
    expect(await page.save([put(byName(shown().workouts, 'Push A'), { notes: 'x' })])).toBe(true)
    const after = await phone.read()
    expect(after.templates[id]!.deletedAt).toBe(`${day(-1)}T12:00:00Z`)
    expect(after.templateOrder).not.toContain(id)
    expect(after.stamps.templates[id]).toBe(stamp)
  })
})

describe('coming back to the page', () => {
  test('leaves it alone while something is typed, and the save brings both together', async () => {
    const { page, phone, shown, state, elsewhere, tab } = await bench()
    const base = byName(shown().workouts, 'Push A')
    const blank: SyncTemplate = byName(shown().templates, 'Blank')
    await elsewhere((document) => {
      document.templates[key(blank.id)]!.name = 'Filled'
      document.stamps.templates[key(blank.id)] = later
    })
    const before = page.data
    state.dirty = true
    await page.comeBack()
    expect(tab.asked).toEqual([])
    expect(page.data).toBe(before)
    expect(await page.save([put(base, { notes: 'x' })])).toBe(true)
    expect((await phone.read()).templates[key(blank.id)]!.name).toBe('Filled')
  })

  test('drops an answer that comes when somebody has begun to type', async () => {
    const { page, state, elsewhere, shown } = await bench()
    await elsewhere((document) => { document.workouts[key(byName(shown().workouts, 'Push A').id)]!.name = 'Other' })
    const before = page.data
    const late = page.comeBack()
    state.dirty = true
    await late
    expect(page.data).toBe(before)
    expect(page.loading).toBe(false)
    state.dirty = false
    await page.comeBack()
    expect(byName(shown().workouts, 'Other')).toBeDefined()
  })

  test('waits for a save, and does not take its place', async () => {
    const { page, shown, tab } = await bench()
    const base = byName(shown().workouts, 'Push A')
    const early = page.comeBack()
    const saving = page.save([put(base, { notes: 'x' })])
    await page.comeBack()
    await Promise.all([early, saving])
    expect(byName(shown().workouts, 'Push A').notes).toBe('x')
    expect(page.loading).toBe(false)
    expect(tab.asked.filter((line) => line === 'GET /api/session')).toHaveLength(1)
  })

  test('signed out during a save shows nothing any more', async () => {
    const { page, shown } = await bench()
    const saving = page.save([put(byName(shown().workouts, 'Push A'), { notes: 'x' })])
    await page.signOut()
    expect(await saving).toBe(false)
    expect(page).toMatchObject({ asksToSignIn: true, data: undefined })
  })
})
