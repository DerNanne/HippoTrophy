import { expect, test } from 'vitest'
import { backupView } from '../src/lib/backupView'
import { contentsOf, idKey, inOrder, isInUse, same, sameGym } from '../src/lib/contents'
import type { SyncTemplate } from '../src/lib/sync'
import { sample } from './documents'

const document = sample()
const file = backupView(document)
const contents = contentsOf(file)

test('has everything there is to change, and each once', () => {
  expect(contents.workouts.size).toBe(Object.keys(document.workouts).length)
  expect(contents.templates.size).toBe(Object.keys(document.templates).length)
  expect(contents.exercises.size).toBe(Object.keys(document.exercises).length)
  expect(contents.gyms.size).toBe(Object.keys(document.gyms).length)
  expect(contents.machines.size).toBe(Object.keys(document.machines).length)
  expect([...contents.exercises.values()].filter((e) => 'catalogKey' in e)).toEqual([])
})

test('the templates stand as they do on the iPhone, the deleted ones too', () => {
  const templates = inOrder(contents)
  expect(templates.filter((t) => !t.deletedAt).map((t) => t.id.toLowerCase())).toEqual(document.templateOrder)
  expect(templates.some((t) => t.deletedAt)).toBe(true)
})

test('ids match whatever their case, as UUIDs do', () => {
  const [template] = inOrder(contents)
  expect(contents.templates.get(idKey(template!.id.toLowerCase()))).toBe(template)
  expect(same(template, { ...template!, id: template!.id.toLowerCase() })).toBe(true)
})

test('an absent value and a missing key are the same', () => {
  const template = inOrder(contents)[0]!
  const { gym: _, ...without } = template
  const absent: SyncTemplate = { ...without, gym: undefined }
  expect(same<SyncTemplate>(absent, without)).toBe(true)
  expect(same(template, { ...template, name: `${template.name}!` })).toBe(false)
  expect(same(template, undefined)).toBe(false)
})

test('machines in another order are the same gym', () => {
  const gym = { name: 'Beach', machines: ['Sled', 'Tower'] }
  expect(sameGym(gym, { name: 'Beach', machines: ['tower', 'Sled'] })).toBe(true)
  expect(sameGym(gym, { name: 'Beach', machines: ['Sled'] })).toBe(false)
})

test('an own exercise is in use where it was logged, one of the catalog under its name is not it', () => {
  const entries = [...contents.workouts.values(), ...contents.templates.values()].flatMap((s) => s.exercises)
  const own = entries.find((e) => e.catalogKey == null)!.exercise
  expect(isInUse(contents, own.toUpperCase())).toBe(true)
  const [catalog] = [...contents.catalog.values()].filter((e) => entries.some((n) => n.exercise === e.name && n.catalogKey != null))
  expect(isInUse(contents, catalog!.name)).toBe(false)
})
