import { readFileSync } from 'node:fs'
import { strToU8, zipSync } from 'fflate'
import { describe, expect, test } from 'vitest'
import { BackupError, parseBackup, type BackupFile } from '../src/lib/backup'
import { backupOf } from '../src/lib/backupView'
import { addedText, broughtIn, unpack, type Arriving } from '../src/lib/bringing'
import type { SyncDocument } from '../src/lib/document'
import { everything, exportBackup, photosIn } from '../src/lib/exporting'
import { sound } from '../src/lib/soundBackup'
import { byNames, emptyDocument, sample } from './documents'

/** A backup brought into the document, compared with what the app makes of the same one. */

const exported = (name: string) => readFileSync(new URL(`../../../export/${name}`, import.meta.url), 'utf8')
const at = new Date('2026-12-20T10:00:00Z')
const now = '2026-12-20T10:00:00Z'
const all = { exercises: true, workouts: true, templates: true }

const raw = parseBackup(exported('coverage-backup.json'))
const file = sound(raw)
const { catalog } = sample()
const pictured = <T extends { name: string; photo?: { hash: string } }>(table: Record<string, T>, name: string) =>
  Object.values(table).find((record) => record.name === name)!.photo!.hash
/** The photos the app had for this file, by the name the file has for them. */
const photos = new Map([
  ...file.exercises!.flatMap((e) => (e.photo ? [[e.photo, pictured(sample().exercises, e.name)] as const] : [])),
  ...file.machines!.flatMap((m) => (m.photo ? [[m.photo, pictured(sample().machines, m.name)] as const] : [])),
])
const bring = (document: SyncDocument, arriving: Partial<Arriving> = {}, choice = all) =>
  broughtIn(document, { file, photos, ...arriving }, choice, { at, zone: 'utc' })
const nothing = (): SyncDocument => ({ ...emptyDocument(), catalog })
/** A backup of one workout, or of whatever is said. */
const small = (change: Partial<BackupFile>): BackupFile => sound({ formatVersion: raw.formatVersion, exportedAt: now, ...change })
const byName = <T extends { name: string }>(table: Record<string, T>, name: string): T | undefined => Object.values(table).find((r) => r.name === name)

const cases = JSON.parse(exported('coverage-document-imports.json')) as { withExercises: boolean; file?: BackupFile; before: SyncDocument; after: SyncDocument }[]
/** What the app makes of the file where nothing was. */
const fresh = cases.find(({ file, before }) => !file && Object.keys(before.workouts).length === 0)!.after

describe('as the app does it', () => {
  const titled = cases.map(({ withExercises, file: odd, before, after }) => {
    const into = Object.keys(before.workouts).length > 0 ? 'what is there already' : 'nothing'
    const title = odd ? 'the odd corners' : `into ${into}, ${withExercises ? 'with' : 'without'} the exercises of the file`
    return [title, withExercises, odd && sound(odd), before, after] as const
  })

  test('there is a case of each kind', () => {
    expect(titled.map(([title]) => title)).toEqual([
      'into what is there already, with the exercises of the file',
      'into what is there already, without the exercises of the file',
      'into nothing, with the exercises of the file',
      'the odd corners',
    ])
    expect(photos.size).toBe(2)
  })

  test.each(titled)('%s', (_, withExercises, odd = file, before, after) => {
    const { exercises: __, ...rest } = odd
    const { document } = bring({ ...before, catalog }, { file: withExercises ? odd : rest })
    expect(byNames(document)).toEqual(byNames({ ...after, catalog }))
  })
})

describe('what is brought in', () => {
  test('is a document of its own: the one before stays as it was', () => {
    const before = nothing()
    const copy = structuredClone(before)
    expect(bring(before).changes).toBe(true)
    expect(before).toEqual(copy)
  })

  test('a second time is nothing', () => {
    const once = bring(nothing()).document
    const twice = bring(once)
    expect(twice.document).toEqual(once)
    expect(twice.changes).toBe(false)
    expect(addedText(twice)).toBe('Nothing new to bring.')
    expect(twice.known).toMatchObject({ workouts: file.workouts!.length, templates: file.templates!.length })
  })

  test('of its own backup is nothing, whatever the document holds', () => {
    const document = sample()
    const own = sound(backupOf(document, at, 'utc'))
    const hashes = new Map(photosIn(own, everything).map((name) => [name, 'x']))
    expect(bring(document, { file: own, photos: hashes }).document).toEqual(document)
  })

  test('has a stamp, and what was there keeps its own', () => {
    const [id] = Object.keys(sample().workouts)
    const before = nothing()
    before.workouts[id!] = { ...sample().workouts[id!]!, name: 'Changed since', exercises: [], gym: undefined }
    before.stamps.workouts[id!] = '2026-01-01T00:00:00Z'
    const { document, known } = bring(before)
    expect(known.workouts).toBe(1)
    expect(document.workouts[id!]!.name).toBe('Changed since')
    expect(document.stamps.workouts[id!]).toBe('2026-01-01T00:00:00Z')
    expect(new Set(Object.entries(document.stamps.workouts).filter(([other]) => other !== id).map(([, stamp]) => stamp))).toEqual(new Set([now]))
    expect(before.workouts[id!]!.exercises).toEqual([])
  })

  test('is only what was chosen, and what that needs', () => {
    const only = bring(nothing(), {}, { exercises: false, workouts: false, templates: true })
    expect(only.added.workouts).toBe(0)
    expect(only.document.measurements).toEqual({})
    expect(only.added.templates).toBe(file.templates!.length)
    const needed = new Set(file.templates!.flatMap((t) => t.exercises).filter((e) => e.catalogKey === undefined).map((e) => e.exercise))
    expect(new Set(Object.values(only.document.exercises).map((e) => e.name))).toEqual(needed)
    // With the file's own fields, not made up from a set.
    for (const { name, fields } of Object.values(only.document.exercises)) {
      expect(fields).toEqual(file.exercises!.find((e) => e.name === name)?.fields ?? fields)
    }
  })

  test('leaves no reference open', () => {
    const { document } = bring(nothing())
    const sessions = [...Object.values(document.workouts), ...Object.values(document.templates)]
    const entries = sessions.flatMap((s) => s.exercises)
    expect(sessions.filter((s) => s.gym && !document.gyms[s.gym])).toEqual([])
    expect(entries.filter((e) => e.machine && !document.machines[e.machine])).toEqual([])
    expect(entries.filter((e) => e.exercise.own && !document.exercises[e.exercise.own])).toEqual([])
    const ids = [...entries, ...entries.flatMap((e) => e.sets)].map((part) => part.id)
    expect(new Set(ids).size).toBe(ids.length)
  })

  test('keeps the ids it is given when it is made again', () => {
    const ids = new Map<string, string>()
    const idFor = (record: string) => ids.get(record) ?? ids.set(record, crypto.randomUUID()).get(record)!
    const make = () => broughtIn(nothing(), { file, photos }, all, { at, zone: 'utc', idFor }).document
    expect(Object.keys(make().exercises).sort()).toEqual(Object.keys(make().exercises).sort())
  })
})

describe('an exercise', () => {
  const own = file.exercises!.find((e) => e.name === 'Leg Extension')

  test('that says something else here stays, and is named', () => {
    const before = bring(nothing()).document
    const id = Object.keys(before.exercises).find((key) => before.exercises[key]!.name === own!.name)!
    before.exercises[id] = { ...before.exercises[id]!, category: before.exercises[id]!.category === 'Cardio' ? 'Mobility' : 'Cardio' }
    expect(bring(before).differing).toContain(own!.name)
    expect(bring(bring(nothing()).document).differing).not.toContain(own!.name)
    const { document } = bring(before)
    expect(document.exercises[id]).toEqual(before.exercises[id])
  })

  test('nobody describes is made from its first set', () => {
    const values = [{ key: 'weight', label: 'Assist', type: 'assistance', number: 20 }, { key: 'reps', label: 'Reps', type: 'reps', number: 8 }]
    const entry = {
      exercise: 'Sandbag Carry', notes: '', instructions: '', mode: 'bilateral', assistance: 'machine', effortScale: 'off',
      sets: [{ side: 'both', done: true, values }, { side: 'both', done: true, values }],
    }
    const workout = { id: crypto.randomUUID(), name: 'Beach', date: now, notes: '', exercises: [entry] }
    const { document, added } = bring(nothing(), { file: small({ workouts: [workout] }) })
    expect(added.exercises).toBe(1)
    expect(byName(document.exercises, 'Sandbag Carry')).toMatchObject({
      category: 'Strength', tracksSets: true, offersAssistance: true,
      fields: [{ key: 'weight', label: 'Weight', type: 'weight' }, { key: 'reps', label: 'Reps', type: 'reps' }],
    })
    expect(document.workouts[workout.id]!.exercises[0]!.sets[0]!.values).toEqual(values)
  })

  test('of a catalog nobody here knows, and that the file does not describe, is made an own one', () => {
    const entry = {
      exercise: 'Future Lift', catalogKey: 'future-lift', notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off',
      sets: [{ side: 'both', done: true, values: [{ key: 'f1', label: 'Hold', type: 'time', number: 30 }] }],
    }
    const { document } = bring(nothing(), { file: small({ workouts: [{ id: crypto.randomUUID(), name: 'Beach', date: now, notes: '', exercises: [entry] }] }) })
    expect(Object.values(document.exercises)).toMatchObject([{ name: 'Future Lift', category: '', tracksSets: false, sides: 'both' }])
  })

  test('without a name is none, and twice the same is one', () => {
    const { document } = bring(nothing(), { file: small({ exercises: [{ ...own!, name: ' ' }, own!, { ...own!, name: own!.name.toUpperCase() }] }) })
    expect(Object.values(document.exercises).map((e) => e.name)).toEqual([own!.name])
  })
})

describe('an own exercise beside the catalog\'s of its name', () => {
  const [key, bench] = Object.entries(catalog.exercises).find(([, e]) => e.name === 'Barbell Bench Press')!
  const tempo = { key: 'f1', label: 'Tempo', type: 'text' }
  const theirs = { ...bench, catalogKey: key }
  const own = { ...bench, muscleGroupNames: ['chest'], fields: [...bench.fields, tempo] }
  const values = [{ key: 'weight', label: 'Weight', type: 'weight', number: 80 }, { key: 'reps', label: 'Reps', type: 'reps', number: 8 }, { ...tempo, text: '3-1-1' }]
  const entry = {
    exercise: bench.name, notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off',
    sets: [{ side: 'both', done: true, values }],
  }
  const workout = { id: crypto.randomUUID(), name: 'Push', date: now, notes: '', exercises: [entry] }

  test.each([['after', [theirs, own]], ['before', [own, theirs]]])('comes along with its workout, listed %s it', (_, exercises) => {
    const { document, added, differing } = bring(nothing(), { file: small({ exercises, workouts: [workout] }) })
    const [id, ...more] = Object.keys(document.exercises)
    expect(more).toEqual([])
    expect(document.exercises[id!]).toMatchObject({ name: bench.name, fields: own.fields })
    expect(document.workouts[workout.id]!.exercises).toMatchObject([{ exercise: { own: id }, sets: [{ values }] }])
    expect(added.exercises).toBe(1)
    expect(differing).toEqual([])
  })

  test('comes along with its workout where the exercises stay behind', () => {
    const { document } = bring(nothing(), { file: small({ exercises: [theirs, own], workouts: [workout] }) }, { ...all, exercises: false })
    expect(document.workouts[workout.id]!.exercises[0]!.exercise).toEqual({ own: Object.keys(document.exercises)[0] })
  })

  test('is the catalog\'s where the file has it alone', () => {
    const { document } = bring(nothing(), { file: small({ exercises: [own], workouts: [workout] }) })
    expect(document.exercises).toEqual({})
    expect(document.workouts[workout.id]!.exercises[0]!.exercise).toEqual({ catalog: key })
  })
})

describe('two fields of one title', () => {
  const load = (key: string) => ({ key, label: 'Load', type: 'number' })
  const reps = { key: 'reps', label: 'Reps', type: 'reps' }
  const row = (...fields: { key: string; label: string; type: string }[]) => ({
    name: 'Drop Row', category: 'Strength', muscleGroupNames: ['back'], tracksSets: true, sides: 'both', fields,
  })
  const workout = (...values: { key: string; label: string; type: string; number: number }[]) => ({
    id: crypto.randomUUID(), name: 'Pull', date: now, notes: '',
    exercises: [{
      exercise: 'Drop Row', notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off',
      sets: [{ side: 'both', done: true, values }],
    }],
  })
  const here = () => bring(nothing(), { file: small({ exercises: [row(load('f1'), load('f2'), reps)] }) }).document
  const brought = (file: BackupFile) => bring(here(), { file }).document.workouts[file.workouts![0]!.id]!.exercises[0]!.sets[0]!.values

  test('keep their values apart, whatever their keys are', () => {
    for (const [first, second] of [['f1', 'f2'], ['f7', 'f8']] as const) {
      const file = small({
        exercises: [row(load(first), load(second), reps)],
        workouts: [workout({ ...load(first), number: 10 }, { ...load(second), number: 20 }, { ...reps, number: 8 })],
      })
      expect(brought(file)).toEqual([{ ...load('f1'), number: 10 }, { ...load('f2'), number: 20 }, { ...reps, number: 8 }])
    }
  })

  test('are two: with one more of them, it is another exercise, and its values stay as they were logged', () => {
    const values = [{ ...load('f1'), number: 10 }, { ...load('f2'), number: 20 }, { ...load('f3'), number: 30 }, { ...reps, number: 8 }]
    const file = small({ exercises: [row(load('f1'), load('f2'), load('f3'), reps)], workouts: [workout(...values)] })
    expect(brought(file)).toEqual(values)
    expect(bring(here(), { file }).differing).toEqual(['Drop Row'])
  })
})

describe('a backup file', () => {
  const jpeg = (last: number) => new Uint8Array([0xff, 0xd8, 0xff, last])
  const zipped = (pictures: Record<string, Uint8Array>) => zipSync({ 'backup.json': strToU8(exported('coverage-backup.json')), ...pictures })
  const [first, second] = [...photos.keys()]

  test('comes with its photos by their hash', async () => {
    const { arriving, photos: bytes } = await unpack(zipped({ [first!]: jpeg(1), [second!]: jpeg(2) }))
    expect([...arriving.photos.keys()].sort()).toEqual([first, second].sort())
    expect(bytes.get(arriving.photos.get(first!)!)).toEqual(jpeg(1))
    expect([...bytes.keys()].every((hash) => /^[0-9a-f]{64}$/.test(hash))).toBe(true)
    expect(broughtIn(nothing(), arriving, all).photosMissing).toBe(0)
  })

  test('says which photos are missing, or are none', async () => {
    const { arriving } = await unpack(zipped({ [first!]: strToU8('<svg/>') }))
    const { photosMissing, document } = broughtIn(nothing(), arriving, all)
    expect(photosMissing).toBe(2)
    expect(Object.values(document.exercises).filter((e) => e.photo)).toEqual([])
  })

  test('exported here is one the import reads, photos and all', async () => {
    const document = sample()
    const backup = backupOf(document, at, 'utc')
    expect(JSON.stringify(backup.workouts)).not.toMatch(/"own"/)
    const names = photosIn(backup, everything)
    expect(names).toHaveLength(2)
    const out = exportBackup(backup, new Map(names.map((name, i) => [name, jpeg(i)])), everything, at)
    const { arriving } = await unpack(out.bytes)
    expect(arriving.photos.size).toBe(2)
    const back = broughtIn(nothing(), { file: arriving.file, photos: new Map([...arriving.photos.keys()].map((name) => [name, name.replace(/^photos\/|\.jpg$/g, '')])) }, all, { at, zone: 'utc' })
    expect(byNames(back.document)).toEqual(byNames({ ...fresh, catalog }))
  })
})

describe('a damaged backup', () => {
  type Loose = Record<string, unknown>
  /** The file with one thing in it changed. */
  const broken = (change: (file: { workouts: (Loose & { exercises: (Loose & { sets: Loose[] })[] })[]; exercises: Loose[]; templates: Loose[] }) => void) => {
    const copy = JSON.parse(exported('coverage-backup.json'))
    change(copy)
    return copy as BackupFile
  }

  test('is refused with the place that is wrong', () => {
    const cases: [string, BackupFile][] = [
      ['workouts[1].date', broken((f) => { f.workouts[0]!.date = 'yesterday' })],
      ['workouts[2].id', broken((f) => { f.workouts[1]!.id = '7' })],
      ['workouts[1].exercises[1].sets', broken((f) => { delete (f.workouts[0]!.exercises[0] as Loose).sets })],
      ['workouts[1].durationSeconds', broken((f) => { f.workouts[0]!.durationSeconds = 12.5 })],
      ['exercises[1].fields', broken((f) => { f.exercises[0]!.fields = 'weight' })],
      ['templates[1].name', broken((f) => { delete f.templates[0]!.name })],
    ]
    for (const [place, file] of cases) {
      expect(() => sound(file), place).toThrowError(BackupError)
      expect(() => sound(file), place).toThrowError(new RegExp(`damaged: ${place.replace(/[[\].]/g, '\\$&')} `))
    }
  })

  test('a word the app does not know is taken as the app takes it', () => {
    const workout = sound(broken((f) => Object.assign(f.workouts[0]!.exercises[0]!, { mode: 'threeSided', assistance: 'friend', effortScale: 'pain' }))).workouts![0]!
    expect(workout.exercises[0]).toMatchObject({ mode: 'bilateral', assistance: 'unassisted', effortScale: 'off' })
  })

  test('what is sound stays what it says', () => {
    const lower = (value: string) => value.toLowerCase()
    expect(sound(raw).workouts!.map((w) => w.id)).toEqual(raw.workouts!.map((w) => lower(w.id)))
    expect(sound(file)).toEqual(file)
  })
})
