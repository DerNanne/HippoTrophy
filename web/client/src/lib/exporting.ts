import { strToU8, zipSync, type Zippable } from 'fflate'
import type { BackupFile } from './backup'

/**
 * A backup to keep or share, made in the browser the way the app's
 * Backup → Export makes one (`BackupFlow.swift`, `ExportBackupView.swift`):
 * the parts left on, gyms and machines always along; with photos a ZIP of
 * `backup.json` and `photos/`, without them the JSON alone. It is made from
 * the backup the iPhone uploaded last, key for key, so the app reads it as
 * one of its own.
 */
export interface Selection {
  exercises: boolean
  workouts: boolean
  templates: boolean
  /** With the exercises and the machines. */
  photos: boolean
}

export const everything: Selection = { exercises: true, workouts: true, templates: true, photos: true }

export function isEmpty(selection: Selection): boolean {
  return !selection.exercises && !selection.workouts && !selection.templates
}

/** What the dialog counts: the user's own exercises, and the size of each photo that would go. */
export function summary(file: BackupFile, photos: Map<string, Uint8Array>) {
  const sizes = (paths: (string | undefined)[]) =>
    paths.filter((p): p is string => p != null && photos.has(p)).map((p) => photos.get(p)!.length)
  return {
    ownExercises: (file.exercises ?? []).filter((e) => e.catalogKey == null).length,
    workouts: file.workouts?.length ?? 0,
    templates: file.templates?.length ?? 0,
    exercisePhotos: sizes((file.exercises ?? []).map((e) => e.photo)),
    machinePhotos: sizes((file.machines ?? []).map((m) => m.photo)),
  }
}

/** The names of the photos that go: an exercise's only with the exercises, a machine's always. */
export function photosIn(file: BackupFile, selection: Selection): string[] {
  if (!selection.photos) return []
  const records: { photo?: string }[] = [...(selection.exercises ? (file.exercises ?? []) : []), ...(file.machines ?? [])]
  return [...new Set(records.flatMap(({ photo }) => photo ?? []))]
}

/** `hippotrophy-backup-2026-10-22`, the name the app suggests, in this browser's day. */
export function fileName(now = new Date()): string {
  const pad = (n: number) => String(n).padStart(2, '0')
  return `hippotrophy-backup-${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`
}

type Raw = Record<string, unknown> & { exercises?: Record<string, unknown>[]; machines?: Record<string, unknown>[] }

/**
 * The file: the backup with what is off taken out. A photo goes only with
 * what it belongs to; without photos, no record points at one.
 */
export function exportBackup(
  file: BackupFile,
  photos: Map<string, Uint8Array>,
  selection: Selection,
  now = new Date(),
): { name: string; type: string; bytes: Uint8Array } {
  const raw = structuredClone(file) as unknown as Raw
  if (!selection.exercises) delete raw.exercises
  if (!selection.workouts) delete raw.workouts
  if (!selection.templates) delete raw.templates

  const kept: Zippable = {}
  for (const record of [...(raw.exercises ?? []), ...(raw.machines ?? [])]) {
    const path = record.photo
    if (selection.photos && typeof path === 'string' && photos.has(path)) {
      // A JPEG is packed already; deflating it only costs time.
      kept[path] = [photos.get(path)!, { level: 0 }]
    } else {
      delete record.photo
      delete record.photoFraming
    }
  }

  const json = strToU8(JSON.stringify(raw, null, 2))
  if (Object.keys(kept).length === 0) {
    return { name: `${fileName(now)}.json`, type: 'application/json', bytes: json }
  }
  return { name: `${fileName(now)}.zip`, type: 'application/zip', bytes: zipSync({ 'backup.json': json, ...kept }) }
}

/** Hands the file to the browser to save. */
export function download(name: string, type: string, bytes: Uint8Array) {
  const url = URL.createObjectURL(new Blob([bytes as BlobPart], { type }))
  const link = Object.assign(document.createElement('a'), { href: url, download: name })
  document.body.append(link)
  link.click()
  link.remove()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}
