import { readFileSync } from 'node:fs'
import { expect, test } from 'vitest'
import { parseBackup } from '../src/lib/backup'
import { pictogram } from '../src/lib/pictograms'

const file = parseBackup(readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8'))

/**
 * The pictograms are found by a pattern over the app's asset catalog. A
 * pattern that matches nothing is no error — every tile would show an
 * initial instead — so this says it when the app moves or renames them.
 */
test('every catalog exercise of the backup has its pictogram', () => {
  const keys = (file.exercises ?? []).flatMap((exercise) => (exercise.catalogKey ? [exercise.catalogKey] : []))
  expect(keys.length).toBeGreaterThan(100)
  expect(keys.filter((key) => !pictogram(key))).toEqual([])
  expect(pictogram('back-squat')).toMatch(/pictogram-back-squat.*\.svg/)
})

test('a key the app draws nothing for has none', () => {
  expect(pictogram('no-such-exercise')).toBeUndefined()
})
