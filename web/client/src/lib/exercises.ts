import type { Contents } from './contents'
import { cannotRead, parseDuration } from './editing'
import type { SyncExercise, SyncField } from './sync'
import { categories, exerciseKey, muscleGroups } from './training'

/**
 * Making and changing the user's own exercises, as the app's exercise
 * editor does (`ExerciseEditorView.swift`, `FieldType.swift`): at most six
 * fields, Weight and Reps once each under their fixed keys and titles, the
 * others under a key drawn at random (older ones under `f1`, `f2`…); help
 * only with a weight to log it in.
 */
export const maxFields = 6
export const fieldTypes = ['weight', 'reps', 'number', 'time', 'heartRate', 'text'] as const
export const fieldTypeNames: Record<string, string> = {
  weight: 'Weight', reps: 'Reps', number: 'Number', time: 'Duration', heartRate: 'Heart Rate', text: 'Text', assistance: 'Assist',
}
export const sidesNames: Record<string, string> = { both: 'Both sides at once', one: 'One side at a time', either: 'Undecided' }
export { categories, muscleGroups }

/** A new one as the app's "add" makes it: Strength, sets of weight and reps. */
export function newExercise(name = ''): SyncExercise {
  return {
    name, category: 'Strength', muscleGroupNames: [], secondaryMuscleGroupNames: [], tracksSets: true, sides: 'both',
    offersAssistance: false,
    fields: [{ key: 'weight', label: 'Weight', type: 'weight' }, { key: 'reps', label: 'Reps', type: 'reps' }],
  }
}

function isStandard(type: string): boolean {
  return type === 'weight' || type === 'reps'
}

/** The types still free to add: Weight and Reps once each. */
export function addableTypes(fields: SyncField[]): string[] {
  return fieldTypes.filter((t) => !isStandard(t) || !fields.some((f) => f.type === t))
}

/**
 * The key of a field of the user's own, as the app draws it (`FieldKey.swift`):
 * `f_` and eight hex digits at random, so that two devices adding a field to
 * the same exercise never give one key to two different fields. Counting up
 * did, and gave a field the key of one deleted before it.
 */
export function freshFieldKey(): string {
  const [number] = crypto.getRandomValues(new Uint32Array(1))
  return `f_${number!.toString(16).padStart(8, '0')}`
}

/** A field of a type: a standard one under its fixed key, any other under one from `newKey` no field here has. */
export function addField(exercise: SyncExercise, type: string, newKey: () => string = freshFieldKey): SyncExercise {
  if (exercise.fields.length >= maxFields || !addableTypes(exercise.fields).includes(type)) return exercise
  let key = type
  if (!isStandard(type)) {
    do key = newKey()
    while (exercise.fields.some((f) => f.key === key))
  }
  const label = isStandard(type) ? fieldTypeNames[type]! : ''
  return { ...exercise, fields: [...exercise.fields, { key, label, type }] }
}

export function removeField(exercise: SyncExercise, index: number): SyncExercise {
  const fields = exercise.fields.filter((_, i) => i !== index)
  return { ...exercise, fields, offersAssistance: exercise.offersAssistance && fields.some((f) => f.type === 'weight') }
}

export function moveField(exercise: SyncExercise, index: number, direction: -1 | 1): SyncExercise {
  const to = index + direction
  if (to < 0 || to >= exercise.fields.length) return exercise
  const fields = [...exercise.fields]
  ;[fields[index], fields[to]] = [fields[to]!, fields[index]!]
  return { ...exercise, fields }
}

/** A muscle is main, along the way, or neither; never both. */
export function toggleMuscle(exercise: SyncExercise, muscle: string, as: 'main' | 'secondary'): SyncExercise {
  const main = new Set(exercise.muscleGroupNames)
  const secondary = new Set(exercise.secondaryMuscleGroupNames)
  const [mine, other] = as === 'main' ? [main, secondary] : [secondary, main]
  if (mine.has(muscle)) mine.delete(muscle)
  else {
    mine.add(muscle)
    other.delete(muscle)
  }
  const ordered = (set: Set<string>) => muscleGroups.filter((m) => set.has(m))
  return { ...exercise, muscleGroupNames: ordered(main), secondaryMuscleGroupNames: ordered(secondary) }
}

/** The rest after a set, as typed in: `m:ss`, or plain seconds. */
export function setRest(exercise: SyncExercise, input: string): SyncExercise {
  const { restSeconds: _, restTyped: __, ...others } = exercise
  const plain = /^\d+$/.test(input.trim())
  const parsed = plain ? { seconds: Number(input.trim()) } : parseDuration(input)
  if (!parsed) return { ...others, restTyped: input }
  return parsed.seconds != null ? { ...others, restSeconds: parsed.seconds } : others
}

/**
 * What keeps a draft from being saved, or nothing: a name, free among the
 * own exercises but its own; at least one field, each custom one named; a
 * rest that can be read.
 */
export function problem(draft: SyncExercise, contents: Contents, base: SyncExercise | undefined): string | undefined {
  const name = draft.name.trim()
  if (!name) return 'It needs a name.'
  const taken = contents.exercises.get(exerciseKey(name))
  if (taken && (!base || exerciseKey(base.name) !== exerciseKey(name))) return `An exercise named “${name}” already exists.`
  if (draft.fields.length === 0) return 'It needs a field to log.'
  if (draft.fields.some((f) => !f.label.trim())) return 'Every field needs a title.'
  if (draft.restTyped != null) return cannotRead('Rest', draft.restTyped, 'seconds or m:ss')
  return undefined
}
