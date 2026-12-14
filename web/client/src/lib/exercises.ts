import type { InboxState } from './inbox'
import type { SyncExercise, SyncField } from './sync'
import { categories, exerciseKey, muscleGroups } from './training'

/**
 * Making and changing the user's own exercises, as the app's exercise
 * editor does (`ExerciseEditorView.swift`, `FieldType.swift`): at most six
 * fields, Weight and Reps once each under their fixed keys and titles, the
 * others under `f1`, `f2`…; help only with a weight to log it in.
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

/** A field of a type, under the key the app would give it. */
export function addField(exercise: SyncExercise, type: string): SyncExercise {
  if (exercise.fields.length >= maxFields || !addableTypes(exercise.fields).includes(type)) return exercise
  let key = type
  if (!isStandard(type)) {
    let n = 1
    while (exercise.fields.some((f) => f.key === `f${n}`)) n += 1
    key = `f${n}`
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

/**
 * What keeps a draft from being saved, or nothing: a name, free among the
 * own exercises but its own; at least one field, each custom one named.
 */
export function problem(draft: SyncExercise, state: InboxState, base: SyncExercise | undefined): string | undefined {
  const name = draft.name.trim()
  if (!name) return 'It needs a name.'
  const taken = state.exercises.get(exerciseKey(name))
  if (taken && (!base || exerciseKey(base.name) !== exerciseKey(name))) return `An exercise named “${name}” already exists.`
  if (draft.fields.length === 0) return 'It needs a field to log.'
  if (draft.fields.some((f) => !f.label.trim())) return 'Every field needs a title.'
  return undefined
}
