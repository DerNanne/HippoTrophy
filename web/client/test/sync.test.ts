import { readFileSync } from 'node:fs'
import { expect, test } from 'vitest'
import { parseBackup } from '../src/lib/backup'
import { inOrder, plan, stateOf } from '../src/lib/inbox'
import { moves, suggested } from '../src/lib/merging'
import { inboxFile, syncExercise, syncTemplate, syncWorkout } from '../src/lib/sync'

const file = parseBackup(readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8'))
const appTemplates = JSON.parse(readFileSync(new URL('../../../export/coverage-sync-templates.json', import.meta.url), 'utf8'))
const appExercises = JSON.parse(readFileSync(new URL('../../../export/coverage-sync-exercises.json', import.meta.url), 'utf8'))
const appGyms = JSON.parse(readFileSync(new URL('../../../export/coverage-sync-gyms.json', import.meta.url), 'utf8'))
const appWorkouts = JSON.parse(readFileSync(new URL('../../../export/coverage-sync-workouts.json', import.meta.url), 'utf8'))

// The app compares a change's base with its own template; if the web app built it
// differently, every change would wait as a conflict.
test('builds the same base from a backup as the app does', () => {
  expect((file.templates ?? []).map(syncTemplate)).toEqual(appTemplates)
})

test('builds the same base for a workout as the app does', () => {
  const byDate = [...(file.workouts ?? [])].sort((a, b) => a.date.localeCompare(b.date) || a.id.localeCompare(b.id))
  expect(byDate.map(syncWorkout)).toEqual(appWorkouts)
})

test('builds the same base for an own exercise as the app does', () => {
  const own = (file.exercises ?? []).filter((e) => e.catalogKey == null).map(syncExercise)
  expect(own.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))).toEqual(appExercises)
})

test('builds the same base for a gym as the app does', () => {
  const gyms = [...stateOf(file).gyms.values()].sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
  expect(gyms).toEqual(appGyms)
})

test('names inbox files by time, so the app takes them in order', () => {
  const earlier = inboxFile([], new Date('2026-11-15T10:00:00.123Z'))
  const later = inboxFile([], new Date('2026-11-15T10:00:01Z'))
  expect(earlier.name < later.name).toBe(true)
  expect(earlier.name).toMatch(/^2026-11-15T10-00-00Z-[0-9a-f]{8}\.json$/)
  expect(JSON.parse(earlier.body)).toEqual({ syncFormat: 2, createdAt: '2026-11-15T10:00:00Z', operations: [] })
})

// A merge sent from the web app lands as the app plans it: the same entries moved,
// the same values under the same keys, the same fields on the target.
const appMerges = JSON.parse(readFileSync(new URL('../../../export/coverage-sync-merges.json', import.meta.url), 'utf8'))

const mergeCases: { name: string; index: number }[] = appMerges.map((m: { operation: { base: { name: string } } }, index: number) => ({ name: m.operation.base.name, index }))

test.each(mergeCases)(
  'merges $name as the app does',
  ({ index }) => {
    const expected = appMerges[index]
    const planned = plan([{ name: '1.json', content: { ok: true, file: { syncFormat: 2, createdAt: '2026-10-03T12:00:00Z', operations: [expected.operation] } } }], stateOf(file))
    expect(planned.outcomes.map((o) => o.outcome.kind)).toEqual(['apply'])
    const exercises = [...planned.result.exercises.values()].sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
    expect(exercises).toEqual(expected.exercises)
    expect(inOrder(planned.result)).toEqual(expected.templates)
    const byDate = [...planned.result.workouts.values()].sort((a, b) => a.date.localeCompare(b.date) || a.id.localeCompare(b.id))
    expect(byDate).toEqual(expected.workouts)
  },
)

test('the mapping it suggests is the one the app sent', () => {
  for (const { operation } of appMerges) {
    const target = operation.into.exercise
    expect(moves(suggested(operation.base, target), operation.base)).toEqual(operation.fields)
  }
})
