import { readFileSync } from 'node:fs'
import { describe, expect, test } from 'vitest'
import { parseBackup } from '../src/lib/backup'
import { plan, stateOf, type InboxState } from '../src/lib/inbox'
import { check, importOperations, neededExercises, planImport, summarize } from '../src/lib/importing'

const file = parseBackup(readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8'))
const all = { exercises: true, workouts: true, templates: true }
const empty: InboxState = { templates: new Map(), order: [], workouts: new Map(), exercises: new Map(), gyms: new Map(), machines: new Map(), catalog: new Map() }

describe('into an empty iPhone', () => {
  const importPlan = planImport(file, 0, empty)

  test('everything is new, and comes as one change the iPhone applies whole', () => {
    const operations = importOperations(importPlan, all)
    const checked = check(operations, empty)
    expect(checked.ok).toBe(true)
    const result = plan([{ name: '1.json', content: { ok: true, file: { syncFormat: 2, createdAt: '', operations } } }], empty).result
    expect(result.workouts.size).toBe(file.workouts!.length)
    expect(result.exercises.size).toBe(file.exercises!.filter((e) => e.catalogKey == null).length)
    expect(result.gyms.size).toBe(file.gyms!.length)
    expect(result.machines.size).toBe(file.machines!.length)
  })

  test('templates keep the order of the file', () => {
    const operations = importOperations(importPlan, all)
    const result = plan([{ name: '1.json', content: { ok: true, file: { syncFormat: 2, createdAt: '', operations } } }], empty).result
    expect(result.order).toEqual(file.templates!.map((t) => t.id.toUpperCase()))
  })

  test('the own exercises the workouts need come along without the exercises', () => {
    const needed = neededExercises(importPlan, { exercises: false, workouts: true, templates: false })
    expect(needed.size).toBeGreaterThan(0)
    const ops = importOperations(importPlan, { exercises: false, workouts: true, templates: false })
    expect(ops.filter((o) => o.op === 'putExercise').length).toBe(needed.size)
    expect(ops.some((o) => o.op === 'putTemplate')).toBe(false)
  })
})

describe('into the iPhone it came from', () => {
  const state = stateOf(file)
  const importPlan = planImport(file, 0, state)

  test('nothing is new, and nothing is sent', () => {
    expect(importPlan.workouts.every((w) => !w.isNew)).toBe(true)
    expect(importPlan.exercises.every((e) => e.status === 'same')).toBe(true)
    expect(importPlan.gyms.every((g) => g.status === 'same')).toBe(true)
    expect(importOperations(importPlan, all)).toEqual([])
  })

  test('what differs here stays as it is here, and is named', () => {
    const changed = structuredClone(file)
    const own = changed.exercises!.find((e) => e.catalogKey == null)!
    own.restSeconds = 999
    changed.gyms![0]!.machines = []
    const differing = planImport(changed, 0, state)
    expect(differing.exercises.find((e) => e.record.name === own.name)!.status).toBe('differs')
    expect(differing.gyms[0]!.status).toBe('differs')
    expect(importOperations(differing, all)).toEqual([])
  })

  test('a workout with a new id is added beside the others', () => {
    const more = structuredClone(file)
    more.workouts = [{ ...more.workouts![0]!, id: 'AAAAAAAA-0000-4000-8000-00000000000A' }]
    const ops = importOperations(planImport(more, 0, state), all)
    expect(ops.map((o) => o.op)).toEqual(['putWorkout'])
    expect(check(ops, state).ok).toBe(true)
  })
})

test('what was measured is said to stay out', () => {
  expect(planImport(file, 0, empty).measurements).toBe(true)
  expect(planImport({ ...file, workouts: [] }, 0, empty).measurements).toBe(false)
})

test('photos are said to stay out', () => {
  expect(planImport(file, 2, empty).photos).toBe(true)
})

test('many changes are counted by kind', () => {
  const changes = [
    ...Array.from({ length: 79 }, () => ({ kind: 'workoutAdded' as const, name: 'W', date: '2026-01-01T00:00:00Z' })),
    { kind: 'added' as const, name: 'T' }, { kind: 'reordered' as const },
  ]
  expect(summarize(changes)).toBe('Added 79 workouts, 1 template, and 1 other change')
  expect(summarize([{ kind: 'gymAdded', name: 'Home' }])).toBe('Gym Home added')
})
