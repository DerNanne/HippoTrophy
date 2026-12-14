import { expect, test } from 'vitest'
import { apply, categoryOptions, muscleOptions, offersOnlyOwn, visibleRect, type Browsable, type Filter } from '../src/lib/browsing'

const ex = (name: string, categoryName: string, muscles: string[], own = false): Browsable => ({ name, categoryName, muscleGroupNames: muscles, own })
const all = [
  ex('Squat', 'Strength', ['quads', 'glutes']),
  ex('couch stretch', 'mobility', ['Quads'], true),
  ex('Running', 'Cardio', [], true),
  ex('Juggling', '', []),
  ex('Bench 10', 'Strength', ['chest']),
  ex('Bench 9', 'Strength', ['chest']),
]
const none: Filter = { query: '', onlyOwn: false }
const names = (f: Filter) => apply(f, all).map((e) => e.name)

test('narrows by search, category, muscle and own, all at once, in natural order', () => {
  expect(names(none)).toEqual(['Bench 9', 'Bench 10', 'couch stretch', 'Juggling', 'Running', 'Squat'])
  expect(names({ ...none, query: ' bench ' })).toEqual(['Bench 9', 'Bench 10'])
  expect(names({ ...none, category: 'Mobility' })).toEqual(['couch stretch'])
  expect(names({ ...none, category: '' })).toEqual(['Juggling'])
  expect(names({ ...none, muscle: 'quads' })).toEqual(['couch stretch', 'Squat'])
  expect(names({ ...none, muscle: 'unfiled' })).toEqual(['Juggling', 'Running'])
  expect(names({ ...none, muscle: 'quads', onlyOwn: true })).toEqual(['couch stretch'])
})

test('offers only chips and choices that lead somewhere, and keeps the picked one', () => {
  expect(categoryOptions(none, all)).toEqual(['Strength', 'Cardio', 'Mobility', ''])
  expect(categoryOptions({ ...none, onlyOwn: true }, all)).toEqual(['Cardio', 'Mobility'])
  expect(categoryOptions({ ...none, onlyOwn: true, category: 'Strength' }, all)).toEqual(['Strength', 'Cardio', 'Mobility'])
  expect(muscleOptions(none, all)[0]).toBe('unfiled')
  expect(muscleOptions(none, [all[0]!])[0]).toBe('chest')
  expect(offersOnlyOwn(none, [all[0]!])).toBe(false)
  expect(offersOnlyOwn({ ...none, onlyOwn: true }, [all[0]!])).toBe(true)
})

test('frames a photo as the app does: filled, zoomed about its point, never past an edge', () => {
  // A 4 : 3 photo in a 3 : 2 frame fills the width and shows the middle of the height.
  expect(visibleRect({ x: 0.5, y: 0.5, zoom: 1 }, 4 / 3, 3 / 2)).toEqual({ x: 0, y: expect.closeTo(1 / 18), width: 1, height: expect.closeTo(8 / 9) })
  const zoomed = visibleRect({ x: 0.9, y: 0.1, zoom: 2 }, 3 / 2, 3 / 2)
  expect(zoomed).toEqual({ x: 0.5, y: 0, width: 0.5, height: 0.5 })
  expect(visibleRect({ x: 0.5, y: 0.5, zoom: 10 }, 3 / 2, 3 / 2).width).toBe(0.25)
})
