import { readFileSync } from 'node:fs'
import { expect, test } from 'vitest'
import type { EntryRecord, ExerciseRecord } from '../src/lib/backup'
import type { Field } from '../src/lib/document'
import { aligned, catalogFit, entryFit, fieldFit, ownPlace, sureMoves, verdict, type Misfit, type Place } from '../src/lib/fitting'
import { suggested } from '../src/lib/merging'

/** Every case the app has written down, decided here as it is there. */
const cases = JSON.parse(readFileSync(new URL('../../../export/field-fits.json', import.meta.url), 'utf8')) as {
  fields: { name: string; isOneExercise: boolean; fields: Field[]; target: Field[]; places: Place[]; verdict: string }[]
  catalog: { name: string; exercise: ExerciseRecord; catalog: ExerciseRecord; result: string; reason?: Misfit }[]
  own: { name: string; exercise: ExerciseRecord; own: ExerciseRecord[]; becomes: string; isNew: boolean; moves: Record<string, string> }[]
  entries: { name: string; entry: EntryRecord; target: Field[]; logged: Field[]; places: Place[] }[]
}

test('there are cases of each', () => {
  expect(Object.values(cases).map((list) => list.length > 5)).toEqual([true, true, true, true])
})

test.each(cases.fields.map((one) => [one.name, one] as const))('fields: %s', (_, { isOneExercise, fields, target, places, verdict: said }) => {
  expect(fieldFit(fields, target, isOneExercise)).toEqual(places)
  expect(verdict(places)).toBe(said)
})

test.each(cases.catalog.map((one) => [one.name, one] as const))('the catalog\'s: %s', (_, { exercise, catalog, result, reason }) => {
  const fit = catalogFit(exercise, catalog)
  expect(fit.result).toBe(result)
  expect(fit.result === 'not' ? fit.reason : undefined).toEqual(reason)
})

test.each(cases.own.map((one) => [one.name, one] as const))('the user\'s own: %s', (_, { exercise, own, becomes, isNew, moves }) => {
  const place = ownPlace(exercise, own)
  expect(place.name).toBe(becomes)
  expect(place.index === undefined).toBe(isNew)
  const mapping = place.index === undefined ? [] : [...suggested({ fields: exercise.fields }, { fields: own[place.index]!.fields })]
  expect(Object.fromEntries(mapping.filter(([, to]) => to !== undefined))).toEqual(moves)
})

test.each(cases.entries.map((one) => [one.name, one] as const))('an entry: %s', (_, { entry, target, logged, places }) => {
  const fit = entryFit(entry.sets, target)
  expect(fit.logged.fields).toEqual(logged)
  expect(fit.places).toEqual(places)
})

test('a value nobody has a field for stays, behind the fields and under no key of theirs', () => {
  const fields = [{ key: 'f1', label: 'Laps', type: 'number' }, { key: 'f2', label: 'Duration', type: 'time' }]
  const values = [{ key: 'f1', label: 'Distance (km)', type: 'number', number: 5.2 }, { key: 'f2', label: 'Duration', type: 'time', number: 1745 }, { key: 'f3', label: 'Route', type: 'text' }]
  expect(aligned(values, fields, sureMoves(entryFit([{ values }], fields)), false)).toEqual([
    { key: 'f1', label: 'Laps', type: 'number' },
    { key: 'f2', label: 'Duration', type: 'time', number: 1745 },
    { key: 'f3', label: 'Distance (km)', type: 'number', number: 5.2 },
  ])
})
