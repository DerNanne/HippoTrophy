import type { SyncEntry, SyncExercise, SyncField, SyncFieldMove, SyncValue } from './sync'
import { maxFields } from './exercises'
import { exerciseKey } from './training'

/**
 * Folding one own exercise into another, as the iPhone's Merge Exercises
 * does: the app's `DefinitionMerge` and `FieldMapping`
 * (`HippoTrophy/Backup/FieldMapping.swift`) and `ExerciseMerging.attach`,
 * rule for rule. The web app sends the merge as one operation; the app checks it
 * the same way and writes it with its own merge.
 */

/** Where each field of the first exercise goes: a target key, or `undefined` for a new field. */
export type Mapping = Map<string, string | undefined>

/** Every field paired with a target field of the same title and type, the rest carried over — the app's suggestion. */
export function suggested(source: Pick<SyncExercise, 'fields'>, target: Pick<SyncExercise, 'fields'>): Mapping {
  const mapping: Mapping = new Map()
  const taken = new Set<string>()
  for (const field of source.fields) {
    const match = target.fields.find((t) => !taken.has(t.key) && exerciseKey(t.label) === exerciseKey(field.label) && t.type === field.type)
    if (match) taken.add(match.key)
    mapping.set(field.key, match?.key)
  }
  return mapping
}

export function moves(mapping: Mapping, source: SyncExercise): SyncFieldMove[] {
  return source.fields.map((f) => {
    const to = mapping.get(f.key)
    return to != null ? { from: f.key, to } : { from: f.key }
  })
}

export function mappingOf(moves: SyncFieldMove[]): Mapping {
  const mapping: Mapping = new Map()
  for (const m of moves) if (!mapping.has(m.from)) mapping.set(m.from, m.to)
  return mapping
}

/** The target with the carried-over fields, and how logged keys move — `DefinitionMerge.merge`. */
export interface Merged {
  exercise: SyncExercise
  keyRewrite: Map<string, string>
}

/**
 * Whether the two can be one, and if so the merged exercise; otherwise why
 * not, in the iPhone's words. A catalog exercise keeps its fields.
 */
export function merge(source: SyncExercise, target: SyncExercise, mapping: Mapping, intoCatalog: boolean): { merged: Merged } | { problem: string } {
  if (source.tracksSets !== target.tracksSets) {
    return { problem: 'One of these tracks sets and the other does not. An exercise can only be merged into one of the same kind.' }
  }
  if ((source.sides === 'both' && target.sides === 'one') || (source.sides === 'one' && target.sides === 'both')) {
    return { problem: 'One of these is bilateral and the other unilateral. Their weights are not comparable, so they keep separate histories.' }
  }
  if (intoCatalog) {
    const without = fieldsWithoutCounterpart(source, target)
    if (without.length) {
      return { problem: `“${target.name}” comes with the app and keeps its fields. It has no field for ${without.map((l) => `“${l}”`).join(', ')}, so these two cannot be merged.` }
    }
    if ([...mapping.values()].some((to) => to == null)) {
      return { problem: `“${target.name}” comes with the app and keeps its fields. Map every field to one it has.` }
    }
  }
  const fields: SyncField[] = [...target.fields]
  const keyRewrite = new Map<string, string>()
  const used = new Set<string>()
  const taken = new Set(target.fields.map((f) => f.key))
  for (const field of source.fields) {
    if (!mapping.has(field.key)) return { problem: `“${field.label}” has nowhere to go yet.` }
    const to = mapping.get(field.key)
    if (to != null) {
      const targetField = target.fields.find((f) => f.key === to)
      if (!targetField) return { problem: `“${field.label}” has nowhere to go yet.` }
      if (targetField.type !== field.type) return { problem: `“${field.label}” and “${targetField.label}” are different kinds of value.` }
      if (used.has(to)) return { problem: `Two fields point at “${targetField.label}”.` }
      used.add(to)
      keyRewrite.set(field.key, to)
    } else {
      // A key the target already uses moves to the next free one.
      let key = field.key
      let n = taken.size + 1
      while (taken.has(key)) key = `f${n++}`
      taken.add(key)
      fields.push({ key, label: field.label, type: field.type })
      keyRewrite.set(field.key, key)
    }
  }
  if (fields.length > maxFields) {
    return { problem: `The merged exercise would have ${fields.length} fields; ${maxFields} is the most an exercise can hold.` }
  }
  return { merged: { exercise: { ...target, fields }, keyRewrite } }
}

/** Fields of `source` no field of `target` could take, one each and of the same kind. */
export function fieldsWithoutCounterpart(source: SyncExercise, target: SyncExercise): string[] {
  const free = new Map<string, number>()
  for (const f of target.fields) free.set(f.type, (free.get(f.type) ?? 0) + 1)
  const result: string[] = []
  for (const f of source.fields) {
    const n = free.get(f.type) ?? 0
    if (n > 0) free.set(f.type, n - 1)
    else result.push(f.label)
  }
  return result
}

/**
 * An entry of the merged exercise, as `ExerciseMerging.attach` leaves it:
 * the target's name and catalog key, every set's values under their new
 * keys, titled and ordered as the target's fields, an empty value for each
 * field it lacked. A value under a key the target does not know stays.
 */
export function movedEntry(entry: SyncEntry, target: string, catalogKey: string | undefined, merged: Merged): SyncEntry {
  const { catalogKey: _, ...rest } = entry
  const assisted = entry.assistance !== 'unassisted'
  return {
    ...rest,
    exercise: target,
    ...(catalogKey != null ? { catalogKey } : {}),
    sets: entry.sets.map((set) => ({ ...set, values: aligned(set.values, { fields: merged.exercise.fields, keyRewrite: merged.keyRewrite }, assisted) })),
  }
}

/**
 * One set's values lined up with the fields of the exercise it is of now
 * (`ExerciseMerging.align`): under their new keys, each titled as its field
 * and in the fields' order, an empty one for each field the set lacked. A
 * value under a key the exercise does not know stays as it is.
 */
export function aligned(values: SyncValue[], { fields, keyRewrite }: { fields: SyncField[]; keyRewrite: Map<string, string> }, assisted: boolean): SyncValue[] {
  const placed = values.map((v, index) => ({ index, value: { ...v, key: keyRewrite.get(v.key) ?? v.key } }))
  fields.forEach((field, index) => {
    const asAssist = assisted && field.type === 'weight'
    const label = asAssist ? 'Assist' : field.label
    const found = placed.find((p) => p.value.key === field.key)
    if (found) {
      found.value.label = label
      found.index = index
    } else {
      placed.push({ index, value: { key: field.key, label, type: asAssist ? 'assistance' : field.type } })
    }
  })
  return placed
    .map((p, offset) => ({ ...p, offset }))
    .sort((a, b) => a.index - b.index || a.offset - b.offset)
    .map((p) => p.value)
}
