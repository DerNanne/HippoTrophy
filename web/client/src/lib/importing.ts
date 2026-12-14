import type { BackupFile } from './backup'
import { capitalized, changeText, idKey, plan, same, sameGym, type Change, type InboxState } from './inbox'
import {
  syncExercise, syncFormat, syncTemplate, syncWorkout, type SyncExercise, type SyncGym, type SyncMachine, type SyncOperation, type SyncTemplate,
  type SyncWorkout,
} from './sync'
import { exerciseKey } from './training'

/**
 * A backup file brought in through the web app: compared with what the iPhone will
 * have once it takes what waits, and what is new sent to the inbox like any
 * other change — checked there against what the iPhone has, and undone
 * there with one tap. It adds, it never overwrites, as the app's import
 * adds: a workout or template whose id is here already stays as it is here;
 * an own exercise or a gym of a name that is here already stays as it is
 * here, and the file's differing one is named. Catalog exercises are the
 * app's; photos, what was measured and what came from Apple Health stay out, the inbox carries
 * neither.
 */
export interface ImportPlan {
  workouts: { record: SyncWorkout; isNew: boolean }[]
  templates: { record: SyncTemplate; isNew: boolean }[]
  /** The file's own exercises. */
  exercises: { record: SyncExercise; status: 'new' | 'same' | 'differs' }[]
  gyms: { record: SyncGym; status: 'new' | 'same' | 'differs' }[]
  machines: { record: SyncMachine; isNew: boolean }[]
  /** Whether the file held photos, which do not come along. */
  photos: boolean
  /** Whether it held heart rates, calories or anything from Apple Health,
   * which do not come along either. */
  measurements: boolean
}

/** What to bring; gyms and machines always come along, as in the app's import. */
export interface ImportChoice {
  exercises: boolean
  workouts: boolean
  templates: boolean
}

export function planImport(file: BackupFile, photos: number, state: InboxState): ImportPlan {
  const exercises = (file.exercises ?? [])
    .filter((e) => e.catalogKey == null)
    .map((e) => {
      const record = syncExercise(e)
      const here = state.exercises.get(exerciseKey(record.name))
      return { record, status: !here ? 'new' as const : same(here, record) ? 'same' as const : 'differs' as const }
    })
  const machines = (file.machines ?? []).map((m) => ({ record: { name: m.name }, isNew: !state.machines.has(exerciseKey(m.name)) }))
  const gyms = (file.gyms ?? []).map((g) => {
    const record = { name: g.name, machines: [...g.machines] }
    const here = state.gyms.get(exerciseKey(g.name))
    return { record, status: !here ? 'new' as const : sameGym(here, record) ? 'same' as const : 'differs' as const }
  })
  return {
    workouts: (file.workouts ?? []).map((w) => ({ record: syncWorkout(w), isNew: !state.workouts.has(idKey(w.id)) })),
    templates: (file.templates ?? []).map((t) => ({ record: syncTemplate(t), isNew: !state.templates.has(idKey(t.id)) })),
    exercises: uniqueBy(exercises, (e) => exerciseKey(e.record.name)),
    gyms: uniqueBy(gyms, (g) => exerciseKey(g.record.name)),
    machines: uniqueBy(machines, (m) => exerciseKey(m.record.name)),
    photos: photos > 0 || (file.exercises ?? []).some((e) => e.photo) || (file.machines ?? []).some((m) => m.photo),
    measurements: (file.workouts ?? []).some((w) => w.heartRate || w.energy || w.healthImport),
  }
}

function uniqueBy<T>(items: T[], key: (item: T) => string): T[] {
  const seen = new Set<string>()
  return items.filter((item) => !seen.has(key(item)) && seen.add(key(item)) != null)
}

/**
 * The own exercises the chosen workouts and templates need and the iPhone
 * does not have: they come along even when exercises are left out, or the
 * iPhone would make each one up from its first set.
 */
export function neededExercises(importPlan: ImportPlan, choice: ImportChoice): Set<string> {
  const sessions = [
    ...(choice.workouts ? importPlan.workouts.filter((w) => w.isNew) : []),
    ...(choice.templates ? importPlan.templates.filter((t) => t.isNew) : []),
  ]
  const used = new Set(sessions.flatMap((s) => s.record.exercises).filter((e) => e.catalogKey == null).map((e) => exerciseKey(e.exercise)))
  return new Set(importPlan.exercises.filter((e) => e.status === 'new' && used.has(exerciseKey(e.record.name))).map((e) => exerciseKey(e.record.name)))
}

/**
 * The operations for one inbox file, in the order the app applies them:
 * machines before the gyms they stand in, exercises before the entries of
 * them, templates last and backwards, so each new one standing first leaves
 * them in the file's order.
 */
export function importOperations(importPlan: ImportPlan, choice: ImportChoice): SyncOperation[] {
  const needed = neededExercises(importPlan, choice)
  return [
    ...importPlan.machines.filter((m) => m.isNew).map((m): SyncOperation => ({ op: 'putMachine', machine: m.record })),
    ...importPlan.gyms.filter((g) => g.status === 'new').map((g): SyncOperation => ({ op: 'putGym', gym: g.record })),
    ...importPlan.exercises
      .filter((e) => e.status === 'new' && (choice.exercises || needed.has(exerciseKey(e.record.name))))
      .map((e): SyncOperation => ({ op: 'putExercise', exercise: e.record })),
    ...(choice.workouts ? importPlan.workouts.filter((w) => w.isNew) : []).map((w): SyncOperation => ({ op: 'putWorkout', workout: w.record })),
    ...(choice.templates ? importPlan.templates.filter((t) => t.isNew) : []).reverse().map((t): SyncOperation => ({ op: 'putTemplate', template: t.record })),
  ]
}

/**
 * What the operations come to on the state they were planned on, before
 * they are sent: they apply whole, or the reason they would not.
 */
export function check(operations: SyncOperation[], state: InboxState): { ok: true; changes: Change[] } | { ok: false; reason: string } {
  const outcome = plan([{ name: 'import.json', content: { ok: true, file: { syncFormat, createdAt: '', operations } } }], state).outcomes[0]!.outcome
  if (outcome.kind === 'apply') return { ok: true, changes: outcome.changes }
  return { ok: false, reason: outcome.kind === 'conflict' ? 'It would not apply: something changed in the meantime.' : 'It cannot be read.' }
}

/**
 * Changes in a few words: each named while they are few, counted by kind
 * once they are many — an import adds hundreds.
 */
export function summarize(changes: Change[]): string {
  if (changes.length <= 3) return capitalized(changes.map(changeText).join(', '))
  const kinds: [Change['kind'], string, string][] = [
    ['workoutAdded', 'workout', 'workouts'], ['added', 'template', 'templates'], ['exerciseAdded', 'exercise', 'exercises'],
    ['gymAdded', 'gym', 'gyms'], ['machineAdded', 'machine', 'machines'],
  ]
  const counted = kinds
    .map(([kind, one, many]) => [changes.filter((c) => c.kind === kind).length, one, many] as const)
    .filter(([n]) => n > 0)
    .map(([n, one, many]) => `${n} ${n === 1 ? one : many}`)
  const rest = changes.length - kinds.reduce((sum, [kind]) => sum + changes.filter((c) => c.kind === kind).length, 0)
  const others = `${rest} other ${rest === 1 ? 'change' : 'changes'}`
  if (counted.length === 0) return capitalized(others)
  return `Added ${counted.join(', ')}${rest > 0 ? `, and ${others}` : ''}`
}
