import { readFileSync } from 'node:fs'
import { gzipSync, strToU8 } from 'fflate'
import { describe, expect, test } from 'vitest'
import { parseBackup, type BackupFile, type EntryRecord, type WorkoutRecord } from '../src/lib/backup'
import { backupView, photoName } from '../src/lib/backupView'
import { dayKey, type Zone } from '../src/lib/calendar'
import { DocumentError, documentFormat, largestDocument, lastChange, parseDocument, readDocument, type Entry, type SyncDocument } from '../src/lib/document'
import { activityByDay, exerciseHistories } from '../src/lib/stats'
import { emptyDocument } from './documents'

/**
 * The document the app reads from the store that `coverage-backup.json` was
 * exported from — see export/README.md. What the web app shows and counts,
 * it reads from a backup; so its view of the document has to be that backup.
 */
const exported = (name: string) => readFileSync(new URL(`../../../export/${name}`, import.meta.url), 'utf8')
const backup = parseBackup(exported('coverage-backup.json'))
const document = parseDocument(exported('coverage-document.json'))

/**
 * A backup without what a document does not carry: the order exercises were
 * made in, the numbers photos go by in a ZIP, the hour a planned day began
 * where it was planned; and without the ids, which a backup does not carry.
 * Deleted templates, ties between workouts and the
 * machines of a gym stand in one order, so only what they hold is compared.
 */
function comparable(file: BackupFile, zone: Zone) {
  const byText = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0)
  const photo = <T extends { photo?: string }>(record: T): T => (record.photo ? { ...record, photo: 'a photo' } : record)
  const withoutIds = <T extends { exercises: EntryRecord[] }>(session: T): T => ({
    ...session,
    exercises: session.exercises.map(({ id: _, own: __, ...entry }) => ({ ...entry, sets: entry.sets.map(({ id: _, ...set }) => set) })),
  })
  const templates = (file.templates ?? []).map(withoutIds).map((t) => (t.plannedFor ? { ...t, plannedFor: dayKey(new Date(t.plannedFor), zone) } : t))
  return {
    exercises: (file.exercises ?? []).map(photo).sort((a, b) => byText(a.catalogKey ?? '', b.catalogKey ?? '') || byText(a.name, b.name)),
    workouts: (file.workouts ?? []).map(withoutIds).sort((a, b) => byText(b.date, a.date) || byText(a.id, b.id)),
    shelf: templates.filter((t) => !t.deletedAt),
    deleted: templates.filter((t) => t.deletedAt).sort((a, b) => byText(a.id, b.id)),
    gyms: (file.gyms ?? []).map((g) => ({ ...g, machines: [...g.machines].sort(byText) })).sort((a, b) => byText(a.name, b.name)),
    machines: (file.machines ?? []).map(photo).sort((a, b) => byText(a.name, b.name)),
  }
}

describe('the backup view of the document', () => {
  const view = backupView(document, new Date(backup.exportedAt), 'utc')

  test('holds what the backup of the same store holds', () => {
    expect(comparable(view, 'utc')).toEqual(comparable(backup, 'utc'))
    expect(view.formatVersion).toBe(backup.formatVersion)
    expect(view.exportedAt).toBe(backup.exportedAt)
  })

  test('stands in the order of the backup', () => {
    expect(view.workouts!.map((w) => w.id)).toEqual(backup.workouts!.map((w) => w.id))
    expect(view.templates!.map((t) => t.id)).toEqual(backup.templates!.map((t) => t.id))
    expect(view.gyms).toEqual(backup.gyms)
    expect(view.machines!.map((m) => m.name)).toEqual(backup.machines!.map((m) => m.name))
  })

  test('writes nothing for what is not there, as a backup does', () => {
    expect(JSON.stringify(view)).not.toContain('null')
    const keys = (records: object[]) => [...new Set(records.flatMap((r) => Object.keys(r)))].sort()
    expect(keys(view.workouts!)).toEqual(keys(backup.workouts!))
    expect(keys(view.templates!)).toEqual(keys(backup.templates!))
    const entries = (file: BackupFile) => [...file.workouts!, ...file.templates!].flatMap((w) => w.exercises)
    // But for the ids, which the way back needs.
    expect(keys(entries(view))).toEqual([...keys(entries(backup)), 'id', 'own'].sort())
    expect(keys(entries(view).flatMap((e) => e.sets))).toEqual([...keys(entries(backup).flatMap((e) => e.sets)), 'id'].sort())
  })

  test('counts as the backup counts', () => {
    expect([...activityByDay(view, 'utc')].sort()).toEqual([...activityByDay(backup, 'utc')].sort())
    expect([...exerciseHistories(view).keys()].sort()).toEqual([...exerciseHistories(backup).keys()].sort())
  })

  // A photo is the same photo on every device because it is named by its
  // bytes: their SHA-256, in hex. That the name is the bytes' own is the
  // app's to assure, where the bytes are (`DocumentReaderTests`); the view
  // passes the name on.
  test('names a photo by the hash the document gives it', () => {
    const machine = Object.values(document.machines).find((m) => m.name === 'Leg Extension Black')!
    expect(machine.photo!.hash).toMatch(/^[0-9a-f]{64}$/)
    expect(view.machines!.find((m) => m.name === 'Leg Extension Black')!.photo).toBe(photoName(machine.photo!.hash))
    expect(view.exercises!.filter((e) => e.photo).map((e) => e.name)).toEqual(['Bouldering'])
  })

  test('begins a planned day where the reader is at home', () => {
    const planned = view.templates!.find((t) => t.plannedFor && !t.deletedAt)!
    expect(planned.plannedFor).toBe('2026-10-02T00:00:00Z')
    const here = backupView(document, new Date(), 'local').templates!.find((t) => t.id === planned.id)!
    expect(new Date(here.plannedFor!).getTime()).toBe(new Date(2026, 9, 2).getTime())
  })
})

describe('a document', () => {
  test('is read whole, gzipped or not', () => {
    expect(document.syncFormat).toBe(documentFormat)
    expect(readDocument(strToU8(exported('coverage-document.json')))).toEqual(document)
    expect(readDocument(gzipSync(strToU8(exported('coverage-document.json'))))).toEqual(document)
  })

  test('written in a newer format is refused, not half-read', () => {
    const newer = JSON.stringify({ ...document, syncFormat: documentFormat + 1 })
    expect(() => parseDocument(newer)).toThrowError(expect.objectContaining({ kind: 'tooNew' }))
  })

  test('is nothing else: no backup, no file of changes as it was once sent, none with a section missing', () => {
    const { measurements: _, ...partial } = document
    for (const other of [exported('coverage-backup.json'), '{"syncFormat":2,"operations":[]}', JSON.stringify(partial), '[]', 'null', 'backup']) {
      expect(() => parseDocument(other)).toThrowError(expect.objectContaining({ kind: 'notADocument' }))
    }
    expect(() => readDocument(new Uint8Array([0x1f, 0x8b, 0, 0]))).toThrowError(DocumentError)
  })

  test('writes its ids in lower case, and the view the way a backup writes them', () => {
    const ids = [
      ...Object.keys(document.workouts),
      ...Object.keys(document.templates),
      ...Object.keys(document.exercises),
      ...Object.values(document.workouts).flatMap((w) => [...w.exercises.map((e) => e.id), ...(w.healthImport?.entries.map((e) => e.id) ?? [])]),
    ]
    expect(ids.filter((id) => id !== id.toLowerCase())).toEqual([])
    const view = backupView(document, new Date(), 'utc')
    expect(view.workouts!.map((w) => w.id).filter((id) => id !== id.toUpperCase())).toEqual([])
  })
})

describe('the view, record by record', () => {
  const entry = (id: string, exercise: Entry['exercise'], more: Partial<Entry> = {}): Entry => ({
    id, exercise, notes: '', instructions: '', mode: 'bilateral', assistance: 'unassisted', effortScale: 'off', sets: [], ...more,
  })
  const empty = emptyDocument
  const sledPush = {
    name: 'Sled Push', category: 'Strength', muscleGroupNames: ['quads'], secondaryMuscleGroupNames: [],
    tracksSets: true, sides: 'both', offersAssistance: false, fields: [{ key: 'weight', label: 'Weight', type: 'weight' }],
  }
  const at = new Date('2026-12-14T08:00:00Z')

  test('an entry of an own exercise is called what the exercise is called now', () => {
    const doc = empty()
    doc.exercises['e1'] = { ...sledPush, name: 'Sled Drive' }
    doc.workouts['w1'] = { name: 'Legs', date: '2026-12-14T07:00:00Z', notes: '', exercises: [entry('n1', { own: 'e1' })] }
    expect(backupView(doc, at, 'utc').workouts![0]!.exercises[0]!.exercise).toBe('Sled Drive')
  })

  test('an entry that says its name keeps it: a catalog exercise, or one whose exercise is gone', () => {
    const doc = empty()
    doc.workouts['w1'] = {
      name: 'Legs', date: '2026-12-14T07:00:00Z', notes: '',
      exercises: [entry('n1', { catalog: 'back-squat' }, { name: 'Back Squat' }), entry('n2', { own: 'gone' }, { name: 'Sled Push' })],
    }
    const [squat, sled] = backupView(doc, at, 'utc').workouts![0]!.exercises as [EntryRecord, EntryRecord]
    expect(squat).toMatchObject({ exercise: 'Back Squat', catalogKey: 'back-squat' })
    expect(sled.exercise).toBe('Sled Push')
    expect('catalogKey' in sled).toBe(false)
  })

  test('an entry without a name whose exercise is not there is refused, not made up', () => {
    const doc = empty()
    doc.workouts['w1'] = { name: 'Legs', date: '2026-12-14T07:00:00Z', notes: '', exercises: [entry('n1', { own: 'gone' })] }
    expect(() => backupView(doc, at, 'utc')).toThrowError(expect.objectContaining({ kind: 'inconsistent' }))
  })

  test('supersets are numbered in each workout, from 1, as they come', () => {
    const doc = empty()
    const named = (id: string, superset?: string) => entry(id, { catalog: 'back-squat' }, { name: 'Back Squat', superset })
    doc.workouts['w1'] = {
      name: 'Legs', date: '2026-12-14T07:00:00Z', notes: '',
      exercises: [named('n1', 's-b'), named('n2', 's-b'), named('n3'), named('n4', 's-a'), named('n5', 's-a')],
    }
    doc.workouts['w2'] = { name: 'Legs', date: '2026-12-13T07:00:00Z', notes: '', exercises: [named('n6', 's-c'), named('n7', 's-c')] }
    const [first, second] = backupView(doc, at, 'utc').workouts! as [WorkoutRecord, WorkoutRecord]
    expect(first.exercises.map((e) => e.supersetGroup)).toEqual([1, 1, undefined, 2, 2])
    expect(second.exercises.map((e) => e.supersetGroup)).toEqual([1, 1])
  })

  test('a gym, a machine and what was measured come back by id', () => {
    const doc = empty()
    doc.machines['m2'] = { name: 'Leg Press' }
    doc.machines['m1'] = { name: 'Cable Tower', photo: { hash: 'ab12', framing: { x: 0.5, y: 0.25, zoom: 2 } } }
    doc.gyms['g1'] = { name: 'Harbour Gym', machines: ['m1', 'm2'] }
    doc.workouts['w1'] = {
      name: 'Legs', date: '2026-12-14T07:00:00Z', notes: '', gym: 'g1',
      exercises: [entry('n1', { catalog: 'leg-press' }, { name: 'Leg Press', machine: 'm2' })],
    }
    doc.measurements['w1'] = { energy: { active: 300 } }
    const view = backupView(doc, at, 'utc')
    expect(view.workouts![0]).toMatchObject({ id: 'W1', gym: 'Harbour Gym', energy: { active: 300 } })
    expect(view.workouts![0]!.exercises[0]!.machine).toBe('Leg Press')
    expect(view.gyms).toEqual([{ name: 'Harbour Gym', machines: ['Cable Tower', 'Leg Press'] }])
    expect(view.machines).toEqual([
      { name: 'Cable Tower', photo: 'photos/ab12.jpg', photoFraming: { x: 0.5, y: 0.25, zoom: 2 } },
      { name: 'Leg Press' },
    ])
  })

  test('a catalog exercise has its rest from the settings, an own one its own', () => {
    const doc = empty()
    doc.catalog.exercises['back-squat'] = { ...sledPush, name: 'Back Squat' }
    doc.catalogSettings['back-squat'] = { restSeconds: 240, photo: { hash: 'ab12' } }
    doc.exercises['e1'] = { ...sledPush, restSeconds: 0, photo: { hash: 'cd34' } }
    expect(backupView(doc, at, 'utc').exercises).toEqual([
      { ...sledPush, name: 'Back Squat', catalogKey: 'back-squat', restSeconds: 240 },
      { ...sledPush, restSeconds: 0, photo: 'photos/cd34.jpg' },
    ])
  })

  test('templates stand in the shelf order, one the order misses behind, the deleted last and the latest first', () => {
    const doc = empty()
    const template = (name: string, deletedAt?: string) => ({ name, notes: '', exercises: [], ...(deletedAt ? { deletedAt } : {}) })
    doc.templates = {
      t1: template('Pull'), t2: template('Push'), t3: template('New here'),
      t4: template('Old', '2026-12-01T08:00:00Z'), t5: template('Older', '2026-11-01T08:00:00Z'),
    }
    doc.templateOrder = ['t2', 't4', 'gone', 't1']
    expect(backupView(doc, at, 'utc').templates!.map((t) => t.name)).toEqual(['Push', 'Pull', 'New here', 'Old', 'Older'])
  })

  test('workouts stand by date, the latest first', () => {
    const doc = empty()
    for (const [id, date] of [['w1', '2026-12-10T07:00:00Z'], ['w2', '2026-12-14T07:00:00Z'], ['w3', '2026-12-12T07:00:00Z']] as const) {
      doc.workouts[id] = { name: id, date, notes: '', exercises: [] }
    }
    expect(backupView(doc, at, 'utc').workouts!.map((w) => w.name)).toEqual(['w2', 'w3', 'w1'])
  })

  test('a set comes with everything it has', () => {
    const doc = empty()
    const set = { id: 's1', side: 'left', effort: 8.5, sideOrder: 1, done: true, doneAt: '2026-12-14T07:10:00Z', values: [{ key: 'weight', label: 'Weight', type: 'weight', number: 60 }] }
    doc.workouts['w1'] = { name: 'Legs', date: '2026-12-14T07:00:00Z', notes: '', exercises: [entry('n1', { catalog: 'back-squat' }, { name: 'Back Squat', sets: [set] })] }
    expect(backupView(doc, at, 'utc').workouts![0]!.exercises[0]!.sets).toEqual([set])
  })
})

/**
 * The same on a store of one's own, once, by hand: the app's test
 * `DocumentProbeTests` writes `document.json` and `backup.json` of one store
 * into a folder, and this compares them.
 *
 *     PROBE_FOLDER=/path/to/folder npm test -- document
 */
const probe = process.env.PROBE_FOLDER
test.skipIf(!probe)('the view of a store of one’s own holds what its backup holds', () => {
  const own = parseBackup(readFileSync(`${probe}/backup.json`, 'utf8'))
  const view = backupView(parseDocument(readFileSync(`${probe}/document.json`, 'utf8')), new Date(own.exportedAt), 'local')
  const [seen, wanted] = [comparable(view, 'local'), comparable(own, 'local')]
  for (const part of Object.keys(wanted) as (keyof typeof wanted)[]) {
    expect(seen[part].length, part).toBe(wanted[part].length)
    seen[part].forEach((record, index) => expect(record, `${part} ${index}`).toEqual(wanted[part][index]))
  }
})

describe('the last change', () => {
  const stamped = (stamps: Partial<SyncDocument['stamps']>): SyncDocument => ({ ...document, stamps: { ...document.stamps, ...stamps } })

  test('is the latest stamp of any kind', () => {
    expect(lastChange(stamped({ workouts: { a: '2026-12-14T08:00:00Z', b: '2026-12-15T08:00:00Z' }, gyms: { c: '2026-12-14T23:59:59Z' } }))).toBe('2026-12-15T08:00:00Z')
    expect(lastChange(stamped({ workouts: { a: '2026-12-14T08:00:00Z' }, templateOrder: '2026-12-16T08:00:00Z' }))).toBe('2026-12-16T08:00:00Z')
  })

  test('is unknown before the first stamp', () => {
    expect(lastChange(stamped({}))).toBeUndefined()
  })
})

test('a document that would unpack to more than the app reads is refused before it is unpacked', () => {
  const bytes = gzipSync(strToU8(exported('coverage-document.json')))
  const trailer = new DataView(bytes.buffer, bytes.byteOffset + bytes.byteLength - 4)
  trailer.setUint32(0, largestDocument + 1, true)
  expect(() => readDocument(bytes)).toThrow('This is more data than HippoTrophy Web reads.')
  // One that lies about it gets no more room than it says, and is no document.
  trailer.setUint32(0, 100, true)
  expect(() => readDocument(bytes)).toThrow(DocumentError)
})
