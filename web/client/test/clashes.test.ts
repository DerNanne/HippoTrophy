import { describe, expect, test } from 'vitest'
import { choiceTexts, clashes, clashText, differences, type Clash } from '../src/lib/clashes'
import type { SyncDocument } from '../src/lib/document'
import { mergeDocuments } from '../src/lib/merge'
import { sample } from './documents'

/** What the question says. The words are the app's (`SyncDifferenceTests`). */

const document = sample()
const first = (table: object) => Object.keys(table)[0]!

/** What differs once a record is changed in place. */
function changed(record: string, change: (document: SyncDocument) => void): string[] {
  const next = sample()
  change(next)
  return differences(record, document, next)
}

describe('what differs', () => {
  test('in a workout', () => {
    const id = Object.entries(document.workouts).find(([, w]) => w.exercises.length > 1 && w.exercises[0]!.sets.length > 0)![0]
    const record = `workouts/${id}`
    const words = (change: (workout: SyncDocument['workouts'][string]) => void) => changed(record, (d) => change(d.workouts[id]!))
    expect(words(() => undefined)).toEqual([])
    expect(words((w) => { w.name = 'x'; w.date = '2026-01-01T00:00:00Z'; w.durationSeconds = 1; w.gym = 'x'; w.notes = 'x' }))
      .toEqual(['name', 'date', 'duration', 'gym', 'notes'])
    expect(words((w) => { w.exercises.reverse() })).toEqual(['exercises'])
    expect(words((w) => { w.exercises.pop() })).toEqual(['exercises'])
    expect(words((w) => { w.exercises[0]!.sets.pop() })).toEqual(['sets'])
    expect(words((w) => { w.exercises[0]!.notes = 'x' })).toEqual(['how an exercise is done'])
    expect(words((w) => { w.healthImport = { createdWorkout: true, entries: [] } })).toEqual(['Apple Health'])
  })

  test('in the others', () => {
    const [template, exercise, machine, gym] = [document.templates, document.exercises, document.machines, document.gyms].map(first) as [string, string, string, string]
    expect(changed(`templates/${template}`, (d) => { Object.assign(d.templates[template]!, { plannedFor: '2026-01-01', deletedAt: '2026-01-01T00:00:00Z' }) }))
      .toEqual(['day', 'Recently Deleted'])
    expect(changed(`exercises/${exercise}`, (d) => { Object.assign(d.exercises[exercise]!, { category: 'x', secondaryMuscleGroupNames: ['x'], sides: 'x', restSeconds: 7, photo: { hash: 'x' } }) }))
      .toEqual(['category', 'muscles', 'what is logged', 'rest', 'photo'])
    expect(changed(`machines/${machine}`, (d) => { d.machines[machine] = { name: 'x', photo: { hash: 'x' } } })).toEqual(['name', 'photo'])
    expect(changed(`gyms/${gym}`, (d) => { d.gyms[gym] = { name: 'x', machines: ['x'] } })).toEqual(['name', 'machines'])
  })

  test('nothing, where one of the two does not have it', () => {
    const gym = first(document.gyms)
    expect(changed(`gyms/${gym}`, (d) => { delete d.gyms[gym] })).toEqual([])
  })
})

test('nobody is asked about what is not changed here', () => {
  const record = `measurements/${first(document.measurements)}`
  expect(clashes({ ...mergeDocuments(document, document, document).report, conflicts: [{ record, winner: 'own' }] }, document, document, document)).toEqual([])
})

test('the question says what happened, and the buttons what they do', () => {
  const clash = (more: Partial<Clash>): Clash => ({ record: 'gyms/g', title: 'Gym Cellar', here: ['name'], there: ['machines'], ...more })
  expect(clashText(clash({}))).toBe('Gym Cellar was changed on another device (machines) since this page was loaded. Here you changed it too (name).')
  expect(clashText(clash({ deleted: 'here', here: [] }))).toBe('Gym Cellar was changed on another device (machines) since this page was loaded. Here you deleted it.')
  expect(clashText(clash({ deleted: 'there', there: [] }))).toBe('Gym Cellar was deleted on another device since this page was loaded. Here you changed it (name).')
  expect(choiceTexts([clash({})])).toEqual({ title: 'Changed on Another Device Too', mine: 'Keep My Version', theirs: 'Use the Other Version' })
  expect(choiceTexts([clash({ deleted: 'here' })])).toEqual({ title: 'Changed on Another Device', mine: 'Delete Anyway', theirs: 'Don’t Delete' })
  expect(choiceTexts([clash({ deleted: 'there' })])).toEqual({ title: 'Deleted on Another Device', mine: 'Keep It', theirs: 'Delete It Here Too' })
  expect(choiceTexts([clash({ deleted: 'there' }), clash({})])).toEqual({ title: 'Changed on Another Device Too', mine: 'Keep My Version', theirs: 'Use the Other Version' })
})
