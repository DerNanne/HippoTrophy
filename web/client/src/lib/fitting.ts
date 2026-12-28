import type { ExerciseRecord, SetRecord, ValueRecord } from './backup'
import type { Field } from './document'
import { maxFields } from './exercises'
import { exerciseKey } from './training'

/**
 * Which field a field, or a value, belongs to: the app's `FieldFit`,
 * `CatalogMigration.fit`, `OwnExercises` and `EntryFit`, rule for rule. The
 * app writes its cases down in `export/field-fits.json`.
 */

/**
 * What a field is known by, its title and its kind, and never its key: an
 * own exercise and the catalog's may have one key for two different fields.
 */
export function shape({ label, type }: Pick<Field, 'label' | 'type'>): string {
  return `${type}/${exerciseKey(label)}`
}

export interface Place {
  /**
   * `sure`: this field, the same title and kind. `maybe`: one of these, the
   * same kind alone, and only the user can say. `nowhere`: nothing of its
   * kind is left.
   */
  place: 'sure' | 'maybe' | 'nowhere'
  /** The keys of the fields meant. */
  keys: string[]
}

/** Whether a key was drawn at random (`FieldKey.isDrawn`): then two that are the same mean the same field. */
const isDrawn = (key: string) => /^f_[0-9a-f]{8}$/.test(key)

/**
 * Where each field has its place among `target`'s: at most one, and none
 * shared. Where both are of one exercise of the user's own, a key that was
 * drawn says more than a title: another device may have logged something
 * before it heard of a new title.
 */
export function fieldFit(fields: Field[], target: Field[], isOneExercise = false): Place[] {
  const places: (Place | undefined)[] = fields.map(() => undefined)
  const free = [...target]
  const pair = (isSame: (a: Field, b: Field) => boolean) => {
    fields.forEach((field, index) => {
      if (places[index]) return
      const match = free.findIndex((other) => isSame(field, other))
      if (match >= 0) places[index] = { place: 'sure', keys: [free.splice(match, 1)[0]!.key] }
    })
  }
  // Two fields of one title are told apart by their keys where those are
  // the same, and by their order where not.
  if (isOneExercise) pair((a, b) => a.key === b.key && a.type === b.type && isDrawn(a.key))
  pair((a, b) => a.key === b.key && shape(a) === shape(b))
  pair((a, b) => shape(a) === shape(b))
  const asked = new Map<string, number>()
  return fields.map(({ type }, index) => {
    const known = places[index]
    if (known) return known
    const candidates = free.filter((other) => other.type === type).map(({ key }) => key)
    asked.set(type, (asked.get(type) ?? 0) + 1)
    return asked.get(type)! <= candidates.length ? { place: 'maybe', keys: candidates } : { place: 'nowhere', keys: [] }
  })
}

export type Verdict = 'fits' | 'maybe' | 'doesNotFit'

export function verdict(places: Place[]): Verdict {
  if (places.some(({ place }) => place === 'nowhere')) return 'doesNotFit'
  return places.some(({ place }) => place === 'maybe') ? 'maybe' : 'fits'
}

/** Why an exercise cannot go into another as it is. */
export type Misfit =
  | { kind: 'sets' }
  | { kind: 'sides' }
  | { kind: 'fields'; fields: string[] }
  | { kind: 'tooManyFields'; count: number }

/** What says how an exercise is logged. */
export type Shaped = Pick<ExerciseRecord, 'name' | 'tracksSets' | 'sides' | 'fields'>

function misfitOfKind(exercise: Shaped, target: Shaped): Misfit | undefined {
  if (exercise.tracksSets !== target.tracksSets) return { kind: 'sets' }
  const sides = [exercise.sides, target.sides]
  return sides.includes('both') && sides.includes('one') ? { kind: 'sides' } : undefined
}

/** Whether an exercise is the catalog's: only where every field has its place there, and sets and sides are the same. */
export function catalogFit(exercise: Shaped, catalog: Shaped): { result: 'fits' | 'maybe'; places: Place[] } | { result: 'not'; reason: Misfit } {
  const reason = misfitOfKind(exercise, catalog)
  if (reason) return { result: 'not', reason }
  const places = fieldFit(exercise.fields, catalog.fields)
  const said = verdict(places)
  if (said !== 'doesNotFit') return { result: said, places }
  return { result: 'not', reason: { kind: 'fields', fields: exercise.fields.filter((_, index) => places[index]!.place === 'nowhere').map(({ label }) => label) } }
}

/** Why the one cannot go into the user's other, which would take over the fields it lacks. */
export function misfit(exercise: Shaped, target: Shaped): Misfit | undefined {
  const reason = misfitOfKind(exercise, target)
  if (reason) return reason
  const lacked = fieldFit(exercise.fields, target.fields).filter(({ place }) => place !== 'sure').length
  const total = target.fields.length + lacked
  // One that has more already may stay so.
  return total > Math.max(maxFields, target.fields.length) ? { kind: 'tooManyFields', count: total } : undefined
}

/**
 * Which of the user's own exercises one becomes: that of its name, which
 * takes in what it lacks, and where the two cannot be one the next under
 * that name, "Lauf (2)".
 */
export function ownPlace(exercise: Shaped, own: Shaped[]): { name: string; index?: number } {
  const plain = exercise.name.trim()
  for (let number = 1; ; number += 1) {
    const name = number === 1 ? plain : `${plain} (${number})`
    const index = own.findIndex((other) => exerciseKey(other.name) === exerciseKey(name))
    if (index < 0) return { name }
    if (!misfit(exercise, own[index]!)) return { name: own[index]!.name, index }
  }
}

/** The first of `f1`, `f2`, … from `number` on that is not taken. */
export function freeKey(number: number, taken: Set<string>): string {
  let next = number
  while (taken.has(`f${next}`)) next += 1
  return `f${next}`
}

/** `FieldValue.isEmpty`: no number and no text but blanks. */
export function isEmpty(value: Pick<ValueRecord, 'text' | 'number'>): boolean {
  return value.number == null && (value.text?.trim() ?? '') === ''
}

/** Help in place of a weight is the weight field's. */
const fieldOf = ({ key, label, type }: ValueRecord): Field => (type === 'assistance' ? { key, label: 'Weight', type: 'weight' } : { key, label, type })

/** What a value says of the field it was logged under. */
export function valueId(value: ValueRecord): string {
  return `${value.key}\n${shape(fieldOf(value))}`
}

export interface Logged {
  /** `valueId` of each. */
  ids: string[]
  /** With a key of its own each, also where one key was used for two. */
  fields: Field[]
}

/** What the sets of an entry log, as the fields it would take to log it: every value that is filled, in the order they first come. */
export function loggedFields(sets: Pick<SetRecord, 'values'>[]): Logged {
  const values = sets.flatMap((set) => set.values)
  const used = values.map(({ key }) => key)
  const [ids, fields]: [string[], Field[]] = [[], []]
  for (const value of values) {
    const id = valueId(value)
    if (isEmpty(value) || ids.includes(id)) continue
    const field = fieldOf(value)
    const keys = fields.map(({ key }) => key)
    ids.push(id)
    fields.push(keys.includes(field.key) ? { ...field, key: freeKey(fields.length + 1, new Set([...used, ...keys])) } : field)
  }
  return { ids, fields }
}

/** The keys of the fields values go to, by `valueId`. */
export type Moves = Map<string, string>

export interface EntryFit {
  logged: Logged
  /** One a field of `logged`. */
  places: Place[]
}

/**
 * Where the values of an entry go in an exercise with the fields `target`.
 * It was logged with one that had `source`, of the user's own or not, whose
 * fields went where `keyRewrite` says; a value under none of those speaks for
 * itself.
 */
export function entryFit(
  sets: Pick<SetRecord, 'values'>[], target: Field[], source: Field[] = [], keyRewrite: Map<string, string> = new Map(), isOwn = false,
): EntryFit {
  const logged = loggedFields(sets)
  const places = fieldFit(logged.fields, source, isOwn).map(({ place, keys }): Place | undefined => {
    if (place !== 'sure') return undefined
    const to = keyRewrite.get(keys[0]!)
    return to === undefined ? { place: 'nowhere', keys: [] } : { place, keys: [to] }
  })
  const used = new Set(places.flatMap((known) => known?.keys ?? []))
  const rest = logged.fields.filter((_, index) => !places[index])
  const others = fieldFit(rest, target.filter(({ key }) => !used.has(key)))
  return { logged, places: places.map((known) => known ?? others.shift()!) }
}

/** Where the values go that have their place for sure. */
export function sureMoves({ logged, places }: EntryFit): Moves {
  return new Map(places.flatMap(({ place, keys }, index) => (place === 'sure' ? [[logged.ids[index]!, keys[0]!] as const] : [])))
}

/**
 * One set's values lined up with the fields of the exercise it is of now
 * (`ExerciseMerging.align`): each under the field `moves` says, titled as it
 * and in the fields' order, an empty one for each field the set lacks. One
 * `moves` says nothing of stays as it was logged, behind them and never
 * under the key of a field; an empty one goes.
 */
export function aligned<V extends ValueRecord>(values: V[], fields: Field[], moves: Moves, assisted: boolean): (V | ValueRecord)[] {
  const placed = new Map<string, V>()
  const left: V[] = []
  for (const value of values) {
    if (isEmpty(value)) continue
    const key = moves.get(valueId(value))
    if (key !== undefined && !placed.has(key) && fields.some((field) => field.key === key)) placed.set(key, value)
    else left.push(value)
  }
  const inFields = fields.map((field): V | ValueRecord => {
    const asAssist = assisted && field.type === 'weight'
    const label = asAssist ? 'Assist' : field.label
    const value = placed.get(field.key)
    return value ? { ...value, key: field.key, label } : { key: field.key, label, type: asAssist ? 'assistance' : field.type }
  })
  const taken = new Set(fields.map(({ key }) => key))
  return [...inFields, ...left.map((value) => {
    const key = taken.has(value.key) ? freeKey(taken.size + 1, new Set([...taken, ...left.map((other) => other.key)])) : value.key
    taken.add(key)
    return { ...value, key }
  })]
}
