import { readFileSync } from 'node:fs'
import { strToU8, zipSync } from 'fflate'
import { describe, expect, test } from 'vitest'
import { BackupError, parseBackup, type BackupFile } from '../src/lib/backup'
import { backupOf } from '../src/lib/backupView'
import { addedText, broughtIn, unpack, type Arriving } from '../src/lib/bringing'
import type { SyncDocument } from '../src/lib/document'
import type { Misfit } from '../src/lib/fitting'
import { candidatesOf, catalogsAnswer, catalogText, isSettled, ownText, questionText, type ImportChoice } from '../src/lib/importPlan'
import { everything, exportBackup, photosIn } from '../src/lib/exporting'
import { shelved } from '../src/lib/merge'
import { sound } from '../src/lib/soundBackup'
import { byNames, emptyDocument, sample } from './documents'

/** A backup brought into the document, compared with what the app makes of the same one. */

const exported = (name: string) => readFileSync(new URL(`../../../export/${name}`, import.meta.url), 'utf8')
const at = new Date('2026-12-20T10:00:00Z')
const now = '2026-12-20T10:00:00Z'
const all = { exercises: true, workouts: true, templates: true }

const raw = parseBackup(exported('coverage-backup.json'))
const file = sound(raw)
const { catalog: sampled } = sample()
/**
 * The catalog of the iPhones that brought these in. The sample's was an own
 * Pull-Up once, and still has its fields in the order somebody gave them.
 */
const catalog: SyncDocument['catalog'] = {
  ...sampled,
  exercises: { ...sampled.exercises, 'pull-up': { ...sampled.exercises['pull-up']!, fields: sampled.exercises['back-squat']!.fields } },
}
const pictured = <T extends { name: string; photo?: { hash: string } }>(table: Record<string, T>, name: string) =>
  Object.values(table).find((record) => record.name === name)!.photo!.hash
/** The photos the app had for this file, by the name the file has for them. */
const photos = new Map([
  ...file.exercises!.flatMap((e) => (e.photo ? [[e.photo, pictured(sample().exercises, e.name)] as const] : [])),
  ...file.machines!.flatMap((m) => (m.photo ? [[m.photo, pictured(sample().machines, m.name)] as const] : [])),
])
const bring = (document: SyncDocument, arriving: Partial<Arriving> = {}, choice: ImportChoice = all) =>
  broughtIn(document, { file, photos, ...arriving }, choice, { at, zone: 'utc' })
const nothing = (): SyncDocument => ({ ...emptyDocument(), catalog })
/** A backup of one workout, or of whatever is said. */
const small = (change: Partial<BackupFile>): BackupFile => sound({ formatVersion: raw.formatVersion, exportedAt: now, ...change })
const byName = <T extends { name: string }>(table: Record<string, T>, name: string): T | undefined => Object.values(table).find((r) => r.name === name)

interface AppImport {
  withExercises: boolean
  myExercises: boolean
  file?: BackupFile
  questions: { about: string; name: string; text: string; catalogText: string; ownText: string; answer?: 'catalog' | 'own'; fields: { label: string; type: string; candidates: string[]; picked?: string }[] }[]
  review: { name: string; comes: string; reason?: Misfit; becomes?: string; keepsOwn?: boolean }[]
  before: SyncDocument
  after: SyncDocument
}
const cases = JSON.parse(exported('coverage-document-imports.json')) as AppImport[]
/** What the app makes of the file where nothing was. */
const fresh = cases.find(({ file, before }) => !file && Object.keys(before.workouts).length === 0)!.after

describe('as the app does it', () => {
  const titled = cases.map((one) => {
    const into = Object.keys(one.before.workouts).length > 0 ? 'what is there already' : 'nothing'
    const answers = [...new Set(one.questions.map(({ answer }) => answer ?? 'none'))].join()
    const title = !one.file ? `into ${into}, ${one.withExercises ? 'with' : 'without'} the exercises of the file`
      : one.questions.length === 0 ? 'the odd corners' : `every way to meet, answers: ${answers}${one.myExercises ? '' : ', without My Exercises'}`
    return [title, one] as const
  })

  test('there is a case of each kind', () => {
    expect(titled.map(([title]) => title)).toEqual([
      'into what is there already, with the exercises of the file',
      'into what is there already, without the exercises of the file',
      'into nothing, with the exercises of the file',
      'the odd corners',
      'every way to meet, answers: none',
      'every way to meet, answers: catalog',
      'every way to meet, answers: own',
      'every way to meet, answers: none, without My Exercises',
    ])
    expect(photos.size).toBe(2)
  })

  test.each(titled)('%s', (_, { withExercises, myExercises, file: other, questions, review, before, after }) => {
    const { exercises, ...rest } = other ? sound(other) : file
    const arriving = { file: withExercises ? { ...rest, exercises } : rest }
    const there = { ...before, catalog }
    const choice: ImportChoice = { ...all, exercises: myExercises }

    // Asked the same, in the same words, about the same fields.
    const { plan } = bring(there, arriving, choice)
    expect(plan.questions.map((question) => ({
      about: question.about, name: question.name, text: questionText(question), catalogText: catalogText(question), ownText: ownText(question),
      fields: question.fields.map(({ label, type, candidates }) => ({ label, type, candidates: candidates.map(({ key }) => key) })),
    }))).toEqual(questions.map(({ answer: _, fields, ...question }) => ({ ...question, fields: fields.map(({ picked: _, ...field }) => field) })))
    const shown = plan.items.filter(({ comes }) => ['catalog', 'own', 'merge', 'another'].includes(comes))
    expect(shown.map((item) => ({ name: item.record.name, comes: item.comes, reason: 'reason' in item ? item.reason : undefined })))
      .toEqual(review.map(({ name, comes, reason }) => ({ name, comes, reason })))

    // And answered the same, the same comes of it.
    choice.answers = Object.fromEntries(plan.questions.flatMap((question, index) => {
      const { answer, fields } = questions[index]!
      if (!answer) return []
      return [[question.id, answer === 'own' ? answer : Object.fromEntries(question.fields.map(({ id }, at) => [id, fields[at]!.picked!]))]]
    }))
    choice.keepsOwn = shown.filter((_, index) => review[index]!.keepsOwn).map(({ id }) => id)
    choice.renames = Object.fromEntries(shown.flatMap(({ id, comes }, index) => (comes === 'merge' && review[index]!.becomes ? [[id, review[index]!.becomes!]] : [])))
    const { document } = bring(there, arriving, choice)
    // A new template stands first whether the order says so or not.
    const ordered = (one: SyncDocument) => byNames({ ...one, catalog, templateOrder: shelved(one.templateOrder, one) })
    expect(ordered(document)).toEqual(ordered(after))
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

  test('stays the user\'s own where the file has it alone: the catalog\'s has no tempo', () => {
    const { document, plan } = bring(nothing(), { file: small({ exercises: [own], workouts: [workout] }) })
    expect(plan.items).toMatchObject([{ comes: 'own', reason: { kind: 'fields', fields: ['Tempo'] } }])
    const [id] = Object.keys(document.exercises)
    expect(document.workouts[workout.id]!.exercises).toMatchObject([{ exercise: { own: id }, sets: [{ values }] }])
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

  test('are two: one more of them is a field more, for the exercise here too', () => {
    const file = small({
      exercises: [row(load('f1'), load('f2'), load('f3'), reps)],
      workouts: [workout({ ...load('f1'), number: 10 }, { ...load('f2'), number: 20 }, { ...load('f3'), number: 30 }, { ...reps, number: 8 })],
    })
    expect(brought(file)).toEqual([{ ...load('f1'), number: 10 }, { ...load('f2'), number: 20 }, { ...reps, number: 8 }, { ...load('f3'), number: 30 }])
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

describe('a run', () => {
  const field = (key: string, label: string, type: string, value: number | string) => ({ key, label, type, ...(typeof value === 'number' ? { number: value } : { text: value }) })
  const run = [field('f1', 'Distance (km)', 'number', 5.2), field('f2', 'Duration', 'time', 1745), field('f3', 'Route', 'text', 'Old Mill'), field('f4', 'Avg. Pulse', 'heartRate', 151)]
  const described = (name: string, values: typeof run) => ({
    name, category: 'Cardio', muscleGroupNames: [], tracksSets: false, sides: 'both', fields: values.map(({ key, label, type }) => ({ key, label, type })),
  })
  const logged = (name: string, values: typeof run, catalogKey?: string) => small({
    exercises: catalogKey ? undefined : [described(name, values)],
    workouts: [{
      id: crypto.randomUUID(), name: 'Outside', date: now, notes: '',
      exercises: [{ exercise: name, catalogKey, notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off', sets: [{ side: 'both', done: true, values }] }],
    }],
  })
  /** Every filled value by its title, wherever it stands. */
  const filled = (document: SyncDocument) => Object.values(document.workouts).flatMap((w) => w.exercises).flatMap((e) => e.sets).flatMap((s) => s.values)
    .filter((v) => v.number !== undefined || v.text !== undefined).map(({ label, type, number, text }) => `${label} ${type} ${number ?? text}`).sort()
  const again = (document: SyncDocument) => bring(nothing(), { file: sound(backupOf(document, at, 'utc')) }).document

  test.each([['of the user\'s own', undefined], ['left under the catalog\'s by an import before', 'running']])('with a route, %s, stays what it is, and does so in the next import', (_, key) => {
    const file = logged('Running', run, key)
    const { document } = bring(nothing(), { file })
    expect(filled(document)).toEqual(['Avg. Pulse heartRate 151', 'Distance (km) number 5.2', 'Duration time 1745', 'Route text Old Mill'])
    expect(Object.values(document.exercises).map(({ name }) => name)).toEqual(['Running'])
    expect(filled(again(document))).toEqual(filled(document))
  })

  test('is not guessed at: without an answer 500 metres stay 500 metres', () => {
    const { document, plan } = bring(nothing(), { file: logged('Running', [run[1]!, field('f2', 'Elevation (m)', 'number', 500)]) })
    expect(plan.questions).toHaveLength(1)
    expect(isSettled(plan.questions[0]!, undefined)).toBe(false)
    expect(filled(again(document))).toEqual(['Duration time 1745', 'Elevation (m) number 500'])
  })

  test('is settled only once every field has one of its own', () => {
    const { plan } = bring(nothing(), { file: logged('Exercise Bike', [field('f1', 'Resistance', 'number', 8), field('f2', 'Strecke', 'number', 12)]) })
    const [question] = plan.questions
    const [first, second] = question!.fields.map(({ id }) => id)
    expect(catalogsAnswer(question!)).toEqual({})
    expect(isSettled(question!, { [first!]: 'f3' })).toBe(false)
    expect(isSettled(question!, { [first!]: 'f3', [second!]: 'f3' })).toBe(false)
    expect(candidatesOf(question!, question!.fields[1]!, { [first!]: 'f3' }).map(({ key }) => key)).toEqual(['f2'])
    expect(isSettled(question!, { [first!]: 'f3', [second!]: 'f2' })).toBe(true)
  })
})
