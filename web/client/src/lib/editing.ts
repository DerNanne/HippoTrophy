import type { BackupFile, ExerciseRecord } from './backup'
import { syncDate, type SyncEntry, type SyncSet, type SyncTemplate, type SyncValue, type SyncWorkout } from './sync'
import { exercisesByIdentity, identity, loggedEntries } from './training'

/**
 * What the template editor does to a template, apart from the page that asks
 * for it: each step returns a new template and leaves the old one alone. The
 * rules follow the app's workout editor (`ExerciseEntryEditing.swift`,
 * `SupersetPair.swift`, `insertEntry` in `WorkoutEditorView.swift`), so a
 * template changed here reads on the iPhone as one changed there would.
 */

function clone<T>(value: T): T {
  return structuredClone(value)
}

/** Upper case, as the app writes its ids. */
export function newId(): string {
  return crypto.randomUUID().toUpperCase()
}

/**
 * For an entry or a set, small as in the document. Given when it is made and
 * not when it is saved: a save sent again is the same entries again.
 */
export function newPartId(): string {
  return crypto.randomUUID()
}

export function newTemplate(name: string): SyncTemplate {
  return { id: newId(), name, notes: '', exercises: [] }
}

/** A workout logged afterwards, at the minute it is started here. */
export function newWorkout(now = new Date()): SyncWorkout {
  const minute = new Date(now)
  minute.setSeconds(0, 0)
  return { id: newId(), name: '', date: syncDate(minute), notes: '', exercises: [] }
}

/** Whatever has exercises: a template or a workout. */
type Session = { exercises: SyncEntry[] }

/** Entries of one superset stand together; each block is one exercise or one superset. */
export function blocks(template: Session): { start: number; count: number }[] {
  const result: { start: number; count: number }[] = []
  template.exercises.forEach((entry, index) => {
    const last = result.at(-1)
    const previous = template.exercises[index - 1]
    if (last && entry.supersetGroup != null && previous?.supersetGroup === entry.supersetGroup) last.count += 1
    else result.push({ start: index, count: 1 })
  })
  return result
}

/** Moves the block that holds `index` one block up or down; a superset moves whole. */
export function moveEntry<T extends Session>(template: T, index: number, direction: -1 | 1): T {
  const all = blocks(template)
  const at = all.findIndex((b) => index >= b.start && index < b.start + b.count)
  const to = at + direction
  if (at < 0 || to < 0 || to >= all.length) return template
  const slices = all.map((b) => template.exercises.slice(b.start, b.start + b.count))
  ;[slices[at], slices[to]] = [slices[to]!, slices[at]!]
  return { ...clone(template), exercises: clone(slices.flat()) }
}

/** The entry left behind when its partner goes is an exercise of its own again (`SupersetPair.dissolve`). */
export function removeEntry<T extends Session>(template: T, index: number): T {
  const next = clone(template)
  const [removed] = next.exercises.splice(index, 1)
  if (removed?.supersetGroup != null) {
    const partners = next.exercises.filter((e) => e.supersetGroup === removed.supersetGroup)
    if (partners.length === 1) {
      const partner = partners[0]!
      delete partner.supersetGroup
      for (const set of partner.sets) delete set.supersetPosition
    }
  }
  return next
}

/** The values of a set with nothing in them, for the exercise's fields. */
function emptyValues(exercise: ExerciseRecord): SyncValue[] {
  return exercise.fields.map((field) => ({ key: field.key, label: field.label, type: field.type }))
}

/** Which modes fit an exercise trained this way — `ExerciseSides.modes`. */
export function modesFor(sides: string): string[] {
  switch (sides) {
    case 'both': return ['bilateral']
    case 'one': return ['oneSided', 'perSide']
    default: return ['bilateral', 'oneSided', 'perSide']
  }
}

/**
 * A new entry for an exercise, as the app adds one to a template: the mode
 * it was last logged in if that still fits, its help if it offers one, and
 * one empty set to start from — one on each side when the sides are logged
 * apart. The effort scale is the newest workout's, standing in for the
 * app's setting, which the backup does not carry. In a template the sets
 * are planned; in a workout logged afterwards, done.
 */
export function newEntry(exercise: ExerciseRecord, file: BackupFile, done = false): SyncEntry {
  const key = identity(exercise.name, exercise.catalogKey)
  const logged = loggedEntries(file).sort((a, b) => b.date.getTime() - a.date.getTime())
  const last = logged.find((l) => l.identity === key)?.entry
  const modes = modesFor(exercise.sides)
  const mode = last && modes.includes(last.mode) ? last.mode : modes[0]!
  const assistance = exercise.offersAssistance ? (last?.assistance ?? 'unassisted') : 'unassisted'
  const effortScale = logged[0]?.entry.effortScale ?? 'off'
  const sides = mode === 'perSide' ? ['left', 'right'] : ['both']
  const entry: SyncEntry = {
    id: newPartId(),
    exercise: exercise.name,
    notes: '',
    instructions: '',
    mode,
    assistance,
    effortScale,
    sets: sides.map((side) => ({ id: newPartId(), side, done, values: loggedValues(emptyValues(exercise), assistance) })),
  }
  if (exercise.catalogKey != null) entry.catalogKey = exercise.catalogKey
  return entry
}

/** An assisted entry logs the help in the weight's place (`Assistance.loggedType`). */
function loggedValues(values: SyncValue[], assistance: string): SyncValue[] {
  if (assistance === 'unassisted') return values
  return values.map((v) => (v.type === 'weight' ? { ...v, type: 'assistance', label: 'Assist' } : v))
}

export function addEntry<T extends Session>(template: T, entry: SyncEntry): T {
  const next = clone(template)
  next.exercises.push(clone(entry))
  return next
}

export function canChangeSets(entry: SyncEntry): boolean {
  return entry.supersetGroup == null
}

/**
 * One more set on each side the entry logs: a copy of that side's last set,
 * planned, as the app's copy does — the values are where the next one starts
 * from. Without a set to copy, an empty one for the exercise's fields. At the
 * end of an order chosen freely. Not in a superset: its sets interleave with
 * the partner's, and that is the iPhone's to arrange.
 */
export function addSet(entry: SyncEntry, exercise: ExerciseRecord | undefined, done = false): SyncEntry {
  if (!canChangeSets(entry)) return entry
  const next = clone(entry)
  const sides = entry.mode === 'perSide' ? ['left', 'right'] : ['both']
  const chosenOrder = next.sets.some((s) => s.sideOrder != null)
  for (const side of sides) {
    const last = [...next.sets].reverse().find((s) => s.side === side)
    const fallback = last ?? next.sets.at(-1)
    const values = last
      ? clone(last.values)
      : exercise
        ? loggedValues(emptyValues(exercise), entry.assistance)
        : (fallback?.values ?? []).map(({ key, label, type }) => ({ key, label, type }))
    const set: SyncSet = { id: newPartId(), side, done, values }
    if (last?.effort != null) set.effort = last.effort
    if (chosenOrder) set.sideOrder = Math.max(0, ...next.sets.map((s) => s.sideOrder ?? 0)) + 1
    next.sets.push(set)
  }
  return next
}

export function setDone(entry: SyncEntry, index: number, done: boolean): SyncEntry {
  const next = clone(entry)
  const set = next.sets[index]
  if (set) set.done = done
  return next
}

export function removeSet(entry: SyncEntry, index: number): SyncEntry {
  if (!canChangeSets(entry)) return entry
  const next = clone(entry)
  next.sets.splice(index, 1)
  return next
}

/**
 * A value typed in: a number for numbers (weights in the unit shown, kept in
 * kg; times as `m:ss` or seconds), the text for text. Empty is nothing
 * logged. `undefined` when it cannot be read, and the value stays.
 */
export function parseValue(type: string, input: string, unit: 'kg' | 'lb'): { number?: number; text?: string } | undefined {
  const trimmed = input.trim()
  if (type === 'text') return trimmed === '' ? {} : { text: input }
  if (trimmed === '') return {}
  if (type === 'time') {
    const parts = trimmed.split(':')
    if (parts.length > 3 || parts.some((p) => !/^\d+(\.\d+)?$/.test(p))) return undefined
    return { number: parts.reduce((sum, part) => sum * 60 + Number(part), 0) }
  }
  const number = Number(trimmed.replace(',', '.'))
  if (!Number.isFinite(number) || number < 0) return undefined
  if (type === 'weight' || type === 'assistance') return { number: unit === 'kg' ? number : round(number * 0.45359237) }
  return { number }
}

/** Kilograms from pounds to the gram: what the app keeps of a weight typed in pounds is no finer. */
function round(kg: number): number {
  return Math.round(kg * 1000) / 1000
}

/** A value as the field shows it for typing: what `parseValue` reads back, or what it could not read. */
export function inputText(value: SyncValue, unit: 'kg' | 'lb'): string {
  if (value.typed != null) return value.typed
  if (value.type === 'text') return value.text ?? ''
  if (value.number == null) return ''
  if (value.type === 'time') {
    const s = Math.round(value.number)
    return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`
  }
  if (value.type === 'weight' || value.type === 'assistance') {
    const shown = unit === 'kg' ? value.number : value.number / 0.45359237
    return String(Math.round(shown * 100) / 100)
  }
  return String(value.number)
}

/** What a field gives back: what it was read as, or, if it cannot be read, what was typed. */
export type Typed = Pick<SyncValue, 'number' | 'text' | 'typed'>

export function setValue(entry: SyncEntry, setIndex: number, valueIndex: number, given: Typed): SyncEntry {
  const next = clone(entry)
  const value = next.sets[setIndex]?.values[valueIndex]
  if (!value) return entry
  delete value.number
  delete value.text
  delete value.typed
  if (given.number != null) value.number = given.number
  if (given.text != null) value.text = given.text
  if (given.typed != null) value.typed = given.typed
  return next
}

/** The exercises a template can take: every one the backup holds, by name. */
export function choosableExercises(file: BackupFile): ExerciseRecord[] {
  return [...exercisesByIdentity(file).values()].sort((a, b) => a.name.localeCompare(b.name))
}

/** The exercise an entry is of, if the backup still holds it. */
export function exerciseOf(entry: SyncEntry, file: BackupFile): ExerciseRecord | undefined {
  return exercisesByIdentity(file).get(identity(entry.exercise, entry.catalogKey))
}

/**
 * A duration typed in: `h:mm:ss`, `m:ss`, or plain minutes, which is how one
 * remembers a workout. Empty is not timed; `undefined` when it cannot be read.
 */
export function parseDuration(input: string): { seconds?: number } | undefined {
  const trimmed = input.trim()
  if (trimmed === '') return {}
  if (/^\d+$/.test(trimmed)) return { seconds: Number(trimmed) * 60 }
  const parsed = parseValue('time', trimmed, 'kg')
  return parsed?.number != null ? { seconds: Math.round(parsed.number) } : undefined
}

/** How long a workout took, as typed in. */
export function setDuration(workout: SyncWorkout, input: string): SyncWorkout {
  const { durationSeconds: _, durationTyped: __, ...rest } = workout
  const parsed = parseDuration(input)
  if (!parsed) return { ...rest, durationTyped: input }
  return parsed.seconds != null ? { ...rest, durationSeconds: parsed.seconds } : rest
}

/** What keeps a draft from being saved: the first thing typed into it that cannot be read. */
export function unreadable(session: Session & { durationTyped?: string }): string | undefined {
  if (session.durationTyped != null) return cannotRead('Duration', session.durationTyped, 'minutes or h:mm:ss')
  for (const { exercise, sets } of session.exercises) {
    for (const { typed, type } of sets.flatMap((set) => set.values)) {
      if (typed != null) return cannotRead(exercise, typed, type === 'time' ? 'seconds or m:ss' : 'a number')
    }
  }
  return undefined
}

export function cannotRead(where: string, typed: string, readable: string): string {
  return `⚠️ ${where}: “${typed}” cannot be read. Type ${readable}.`
}

/** A date for a `datetime-local` field, in this browser's time zone, to the minute. */
export function localInput(date: string): string {
  const d = new Date(date)
  const pad = (n: number) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`
}

/** Back from the field; `undefined` when it holds no date. */
export function fromLocalInput(value: string): string | undefined {
  const d = new Date(value)
  return Number.isNaN(d.getTime()) ? undefined : syncDate(d)
}

/** One set's rating; `undefined` clears it, as an unrated set has none. */
export function setEffort(entry: SyncEntry, index: number, effort: number | undefined): SyncEntry {
  const next = clone(entry)
  const set = next.sets[index]
  if (!set) return entry
  if (effort == null) delete set.effort
  else set.effort = effort
  return next
}

/**
 * The entry's scale. A rating means something only on its own scale, so
 * changing it clears them: there is nothing to translate Hard into RIR with.
 */
export function setEffortScale(entry: SyncEntry, scale: string): SyncEntry {
  if (scale === entry.effortScale) return entry
  const next = clone(entry)
  next.effortScale = scale
  for (const set of next.sets) delete set.effort
  return next
}
