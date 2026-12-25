import { readFileSync } from 'node:fs'
import { strFromU8, unzipSync } from 'fflate'
import { expect, test } from 'vitest'
import { parseBackup, readBackup } from '../src/lib/backup'
import { everything, exportBackup, fileName, isEmpty, summary } from '../src/lib/exporting'

const text = readFileSync(new URL('../../../export/coverage-backup.json', import.meta.url), 'utf8')
const file = parseBackup(text)
const now = new Date(2026, 10, 18, 9, 30)

// The backup with a photo for the first exercise and the first machine that has one in the file.
const withPhotos = structuredClone(file)
withPhotos.exercises![0]!.photo = 'photos/91.jpg'
withPhotos.machines![0]!.photo = 'photos/92.jpg'
for (const r of [...withPhotos.exercises!.slice(1), ...withPhotos.machines!.slice(1)]) delete r.photo
const photos = new Map([['photos/91.jpg', new Uint8Array([1, 2, 3])], ['photos/92.jpg', new Uint8Array([4, 5])]])

test('everything, without photos, is the backup itself as JSON', () => {
  const out = exportBackup(file, new Map(), everything, now)
  expect(out.name).toBe('hippotrophy-backup-2026-11-18.json')
  expect(out.type).toBe('application/json')
  const back = JSON.parse(strFromU8(out.bytes))
  const stripped = JSON.parse(text)
  for (const r of [...stripped.exercises, ...stripped.machines]) { delete r.photo; delete r.photoFraming }
  expect(back).toEqual(stripped)
})

test('with photos it is a ZIP the app reads, each photo with its record', () => {
  const out = exportBackup(withPhotos, photos, everything, now)
  expect(out.name.endsWith('.zip')).toBe(true)
  const entries = unzipSync(out.bytes)
  expect(Object.keys(entries).sort()).toEqual(['backup.json', 'photos/91.jpg', 'photos/92.jpg'])
  const read = readBackup(out.bytes)
  expect(read.file.exercises![0]!.photo).toBe('photos/91.jpg')
  expect([...read.photos.get('photos/92.jpg')!]).toEqual([4, 5])
})

test('a part turned off is not in the file; gyms and machines always are', () => {
  const out = exportBackup(withPhotos, photos, { ...everything, exercises: false, templates: false }, now)
  const read = readBackup(out.bytes)
  expect(read.file.exercises).toBeUndefined()
  expect(read.file.templates).toBeUndefined()
  expect(read.file.workouts?.length).toBe(file.workouts!.length)
  expect(read.file.gyms).toEqual(file.gyms)
  // The exercise's photo went with the exercises; the machine's stays.
  expect([...read.photos.keys()]).toEqual(['photos/92.jpg'])
})

test('without photos no record points at one', () => {
  const out = exportBackup(withPhotos, photos, { ...everything, photos: false }, now)
  expect(out.type).toBe('application/json')
  const back = JSON.parse(strFromU8(out.bytes))
  expect(back.exercises.some((e: { photo?: string }) => e.photo)).toBe(false)
  expect(back.machines.some((m: { photo?: string }) => m.photo)).toBe(false)
})

test('the dialog counts what the app counts', () => {
  const counted = summary(withPhotos, everything)
  expect(counted.ownExercises).toBe(file.exercises!.filter((e) => e.catalogKey == null).length)
  expect(counted.photos).toBe(2)
  // How many there would be, also while they are off; an exercise's only with the exercises.
  expect(summary(withPhotos, { ...everything, photos: false }).photos).toBe(2)
  expect(summary(withPhotos, { ...everything, exercises: false }).photos).toBe(1)
  expect(isEmpty({ exercises: false, workouts: false, templates: false, photos: true })).toBe(true)
  expect(fileName(new Date(2026, 0, 5))).toBe('hippotrophy-backup-2026-01-05')
})
