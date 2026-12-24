import { readFileSync, writeFileSync } from 'node:fs'
import { describe, expect, test, vi } from 'vitest'
import { edited } from '../src/lib/applying'
import { parseBackup, type BackupFile } from '../src/lib/backup'
import { backupView } from '../src/lib/backupView'
import { broughtIn } from '../src/lib/bringing'
import type { SyncDocument } from '../src/lib/document'
import {
  addEntry, addSet, choosableExercises, exerciseOf, moveEntry, newEntry, newTemplate, newWorkout, removeEntry, removeSet, setDone, setValue,
} from '../src/lib/editing'
import { newExercise } from '../src/lib/exercises'
import { idKey, stateOf } from '../src/lib/inbox'
import { mergeDocuments } from '../src/lib/merge'
import { plannedCopy, tidied } from '../src/lib/planning'
import { sound } from '../src/lib/soundBackup'
import type { SyncEntry, SyncOperation, SyncTemplate, SyncWorkout } from '../src/lib/sync'
import { measured } from '../src/lib/timedSets'
import { exerciseKey } from '../src/lib/training'
import { deleted, restored } from '../src/lib/trash'
import { emptyDocument, sample } from './documents'

/** What the app and the web app both work out for a document: held together by files in `export/`. */

const file = (name: string) => new URL(`../../../export/${name}`, import.meta.url)
const exported = (name: string) => JSON.parse(readFileSync(file(name), 'utf8'))

describe('as the app does it', () => {
  test('a corrected duration takes the heart rate along', () => {
    const document = sample()
    const cases = exported('coverage-timed-sets.json') as { workout: string; set: string; seconds?: number; typed?: number; heartRate?: number; noted?: number }[]
    expect(cases.length).toBeGreaterThan(10)
    for (const { workout, set: id, seconds, typed, heartRate, noted } of cases) {
      const set = document.workouts[workout.toLowerCase()]!.exercises.flatMap((e) => e.sets).find((s) => s.id === id.toLowerCase())!
      const number = (type: string) => (type === 'time' ? { number: seconds } : type === 'heartRate' && typed !== undefined ? { number: typed } : {})
      const corrected = { ...set, values: set.values.map((v) => ({ ...v, ...number(v.type) })) }
      const after = measured(corrected, document.measurements[workout.toLowerCase()]?.heartRate)
      const says = `${id} for ${seconds} s, typed ${typed}`
      expect(after.values.find((v) => v.type === 'heartRate')?.number, says).toBe(heartRate)
      expect(after.timing!.heartRate, says).toBe(noted)
    }
  })

  test('a planned workout nobody trained goes to Recently Deleted', () => {
    const cases = exported('planned-expiry.json') as { plannedFor: string; today: string; deletedAt?: string }[]
    expect(cases.some((c) => c.deletedAt) && cases.some((c) => !c.deletedAt)).toBe(true)
    for (const { plannedFor, today, deletedAt } of cases) {
      const document = emptyDocument()
      document.templates.t = { name: 'Legs', notes: '', plannedFor, exercises: [] }
      document.templateOrder = ['t']
      const after = tidied(document, new Date(`${today}T08:00:00Z`), 'utc')
      expect(after.templates.t!.deletedAt, `${plannedFor} on ${today}`).toBe(deletedAt)
      expect(after.templateOrder).toEqual(deletedAt ? [] : ['t'])
    }
  })
})

/**
 * The other way round: `web-edited-document.json` is what the web app makes
 * of `coverage-document.json` with every kind of edit it knows. The app's
 * `DocumentApplierTests` applies it and expects to read the same: a document
 * it would read differently, it would take for a change made on the iPhone.
 *
 * When this fails and the change is meant, write the file anew:
 *
 *     WRITE_WEB_EXPORT=1 npm test -- export
 */
test('the document edited here is the one the app is tested with', () => {
  let number = 0
  const ids = vi.spyOn(crypto, 'randomUUID').mockImplementation(() => `0000000a-0000-4000-8000-${String(++number).padStart(12, '0')}`)
  const document = everyEdit()
  ids.mockRestore()
  const text = JSON.stringify(document, sorted, 2) + '\n'
  if (process.env.WRITE_WEB_EXPORT) writeFileSync(file('web-edited-document.json'), text)
  expect(JSON.parse(text)).toEqual(exported('web-edited-document.json'))
})

/** Keys in order, so that a file written anew differs only where something did. */
function sorted(_: string, value: unknown): unknown {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return value
  return Object.fromEntries(Object.entries(value).sort(([a], [b]) => (a < b ? -1 : 1)))
}

/** Some of the app's own backup as if it came from another iPhone: other workouts and templates, one exercise more. */
function arriving(): BackupFile {
  const file = parseBackup(readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8'))
  const other = <T extends { id: string }>(record: T): T => ({ ...record, id: record.id.replace('5E1A0001', '5E1A0002') })
  const [measured, imported, grouped] = [
    file.workouts!.find((w) => w.heartRate && w.energy),
    file.workouts!.find((w) => w.healthImport),
    file.workouts!.find((w) => w.exercises.some((e) => e.supersetGroup != null)),
  ]
  const hang = file.exercises!.find((e) => e.name === 'Dead Hang')!
  const beach = { ...grouped!, name: 'Beach', gym: 'Lake', exercises: grouped!.exercises.map((e, i) => (i === 0 ? { ...e, catalogKey: undefined, exercise: 'Towel Hang', machine: 'Rope' } : e)) }
  return sound({
    ...file,
    exercises: [...file.exercises!, { ...hang, name: 'Towel Hang', restSeconds: 45 }],
    workouts: [...new Set([measured!, imported!, beach])].map(other),
    templates: [file.templates!.find((t) => t.plannedFor)!, file.templates!.find((t) => !t.plannedFor && !t.deletedAt)!].map(other),
  })
}

function everyEdit(): SyncDocument {
  const at = new Date('2026-10-04T09:30:00Z')
  let document = sample()
  const save = (...operations: SyncOperation[]) => {
    const change = edited(document, operations, { at, zone: 'utc' })
    document = mergeDocuments(document, change, document).result
  }
  const file = () => backupView(document, at, 'utc')
  const state = () => stateOf(file())
  const workout = (name: string) => [...state().workouts.values()].find((w) => w.name === name)!
  const template = (name: string) => [...state().templates.values()].find((t) => t.name === name && !t.deletedAt && !t.plannedFor)!
  const exercise = (name: string) => choosableExercises(file()).find((e) => e.name === name)!
  const entry = (session: SyncWorkout | SyncTemplate, index: number, by: (entry: SyncEntry) => SyncEntry) =>
    ({ ...session, exercises: session.exercises.map((e, i) => (i === index ? by(e) : e)) })
  const putWorkout = (next: SyncWorkout, base?: SyncWorkout) => save({ op: 'putWorkout', workout: next, base })
  const putTemplate = (next: SyncTemplate, base?: SyncTemplate) => save({ op: 'putTemplate', template: next, base })

  // A trained workout: its head, a duration corrected, a tick taken back, sets and exercises more and fewer.
  const push = workout('Push A')
  const timed = push.exercises.findIndex((e) => e.sets.some((s) => s.values.some((v) => v.type === 'heartRate')))
  let next: SyncWorkout = { ...push, name: 'Push, corrected', notes: 'Shorter on the bike.', durationSeconds: 3300, gym: [...state().gyms.values()][0]!.name }
  next = entry(next, timed, (e) => setValue(e, 0, 0, { number: 30 })) as SyncWorkout
  const plain = next.exercises.findIndex((e, i) => i !== timed && e.supersetGroup == null && e.sets.length > 1)
  next = entry(next, plain, (e) => addSet(setDone(removeSet(e, 0), 0, false), exerciseOf(e, file()), true)) as SyncWorkout
  putWorkout(addEntry(addEntry(next, newEntry(exercise('Bulgarian Split Squat'), file(), true)), newEntry(exercise('Bouldering'), file(), true)), push)
  // One set more on each side, and the first of the left gone: right and left are numbered apart.
  const sided = [...state().workouts.values()].find((w) => w.exercises.some((e) => e.mode === 'perSide' && e.supersetGroup == null))!
  const place = sided.exercises.findIndex((e) => e.mode === 'perSide' && e.supersetGroup == null)
  putWorkout(entry(sided, place, (e) => {
    const more = addSet(e, exerciseOf(e, file()), true)
    return removeSet(more, more.sets.findIndex((s) => s.side === 'left'))
  }) as SyncWorkout, sided)
  const logged = { ...newWorkout(at), name: 'Beach' }
  putWorkout(addEntry(logged, newEntry(exercise('Bulgarian Split Squat'), file(), true)))
  const gone = [...state().workouts.values()].at(-1)!
  save({ op: 'deleteWorkout', id: gone.id, base: gone })

  // Templates: a superset taken apart, a planned copy of one with two, a new one, one deleted, one back, another order.
  const day = template('Push Day')
  putTemplate(plannedCopy(day, at, 'utc'))
  putTemplate(moveEntry(removeEntry(day, 1), 0, 1), day)
  putTemplate(addEntry(newTemplate('Arms'), newEntry(exercise('Barbell Bench Press'), file())))
  const blank = template('Blank')
  putTemplate(deleted(blank, at), blank)
  const old = [...state().templates.values()].find((t) => t.name === 'Old Climbing')!
  putTemplate(restored(old, at, 'utc'), old)
  save({ op: 'orderTemplates', ids: [...state().order].reverse() })
  const trashed = [...state().templates.values()].find((t) => t.deletedAt && idKey(t.id) !== idKey(blank.id))!
  save({ op: 'deleteTemplate', id: trashed.id, base: trashed })

  // Exercises, gyms and machines: one renamed, one made, one deleted that something points at.
  const used = (name: string) => [...state().workouts.values()].some((w) => w.exercises.some((e) => e.catalogKey == null && e.exercise === name))
  const [first, second] = [...state().exercises.values()].filter((e) => used(e.name))
  save({ op: 'putExercise', exercise: { ...first!, name: `${first!.name}, renamed`, restSeconds: 75 }, base: first })
  save({ op: 'deleteExercise', base: second! })
  save({ op: 'putExercise', exercise: newExercise('Sandbag Carry') })
  const [gym, otherGym] = [...state().gyms.values()]
  save({ op: 'putGym', gym: { ...gym!, name: `${gym!.name}, renamed` }, base: gym })
  save({ op: 'deleteGym', base: otherGym! })
  const [machine, otherMachine] = [...state().machines.values()]
  save({ op: 'putMachine', machine: { name: `${machine!.name}, renamed` }, base: machine })
  save({ op: 'deleteMachine', base: otherMachine! })
  save({ op: 'putMachine', machine: { name: 'Sled' } })
  save({ op: 'putGym', gym: { name: 'Beach', machines: ['Sled'] } })

  // What a merge of two exercises and an import write themselves, not by way of an editor.
  const merges = exported('coverage-document-merges.json') as { operation: Extract<SyncOperation, { op: 'mergeExercise' }> }[]
  const merge = merges.find(({ operation: { base, into } }) =>
    [base, ...(into.catalogKey === undefined ? [into.exercise] : [])].every(({ name }) => state().exercises.has(exerciseKey(name))))!
  save(merge.operation)
  document = broughtIn(document, { file: arriving(), photos: new Map() }, { exercises: true, workouts: true, templates: true }, { at, zone: 'utc' }).document
  return document
}
