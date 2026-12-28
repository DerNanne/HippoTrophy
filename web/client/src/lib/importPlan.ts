import type { BackupFile, EntryRecord, ExerciseRecord, ValueRecord } from './backup'
import type { ExerciseRef, Field, SyncDocument } from './document'
import { catalogFit, entryFit, fieldFit, freeKey, isEmpty, misfit, ownPlace, shape, valueId, type EntryFit, type Misfit, type Place, type Shaped } from './fitting'
import { duration, list } from './format'
import { exerciseKey, identity } from './training'

/**
 * What an import does with the exercises of a file, worked out before
 * anything is written, and what only the user can say of them: the app's
 * `ImportPlanner`, `ImportPlan` and `ImportQuestion`.
 */

/** What to bring; gyms and machines always come along, as in the app's import. */
export interface ImportChoice {
  /** Without them, those come along that the workouts need. */
  exercises: boolean
  workouts: boolean
  templates: boolean
  /** The answers to the questions, by their id. */
  answers?: Record<string, Answer>
  /** Exercises that are the catalog's and are to be the user's own all the same, by what they are (`identity`). */
  keepsOwn?: string[]
  /** Another name for one that would go into the user's own of its name, the same way. */
  renames?: Record<string, string>
}

/** `own`: it stays the user's. Else the key of the catalog's field for each field asked about, by its id. */
export type Answer = 'own' | Record<string, string>

export interface Question {
  id: string
  /** Whether it is about how the file describes the exercise, or about what the file logged under the catalog's. */
  about: 'exercise' | 'logged'
  /** What the catalog calls the exercise. */
  name: string
  fields: Asked[]
  /** The ids of the fields logged together, which cannot go to one. */
  together: string[][]
}

export interface Asked {
  id: string
  label: string
  type: string
  /** The first value the file has for it, as the page shows it. */
  example?: string
  /** The fields of the catalog's exercise it may be. */
  candidates: Field[]
}

/** An exercise as it is here. */
interface Here {
  ref: ExerciseRef
  exercise: Omit<ExerciseRecord, 'photo'>
}

export type Item = { id: string; record: ExerciseRecord } & (
  /** Nothing here is this exercise; without a key it becomes the user's own. */
  | { comes: 'new' }
  /** The same as here. */
  | { comes: 'same'; here: Here }
  /** The catalog's, but filed otherwise: the catalog's unless the user wants it as their own. */
  | { comes: 'catalog'; here: Here }
  /** The catalog's or the user's own: see its question. */
  | { comes: 'asked'; here: Here; places: Place[] }
  /** Not the catalog's of its name: the user's own beside it. */
  | { comes: 'own'; here: Here; reason: Misfit }
  /** Into the user's own of its name, which gains the fields it lacks, unless it is renamed. */
  | { comes: 'merge'; here: Here }
  /** It cannot be that: another one, under the next name. */
  | { comes: 'another'; here: Here; reason: Misfit; becomes: string }
)

export interface ImportPlan {
  /** Those that come in, in the file's order. */
  items: Item[]
  /** What the user has to answer first. */
  questions: Question[]
  /** What the user's own exercises here are called. */
  ownNames: string[]
}

/** The exercise a name or a catalog key means here (`ExerciseNaming.match`): the catalog's by its key; failing that by name, its own kind first. */
export function meant(document: SyncDocument, name: string, catalogKey: string | undefined): ExerciseRef | undefined {
  const { catalog, exercises } = document
  if (catalogKey !== undefined && catalog.exercises[catalogKey]) return { catalog: catalogKey }
  const key = exerciseKey(name)
  const find = (table: Record<string, { name: string }>) => Object.keys(table).sort().find((id) => exerciseKey(table[id]!.name) === key)
  const [own, named] = [find(exercises), find(catalog.exercises)]
  const first = own === undefined ? undefined : { own }
  const second = named === undefined ? undefined : { catalog: named }
  return catalogKey === undefined ? (first ?? second) : (second ?? first)
}

/** A key of its own for each field: the app never gives two of them one, but a file written by hand may. */
function withKeys(fields: Field[]): Field[] {
  const taken = new Set<string>()
  return fields.map((field, index) => {
    const key = taken.has(field.key) ? freeKey(index + 1, new Set([...taken, ...fields.map((other) => other.key)])) : field.key
    taken.add(key)
    return key === field.key ? field : { ...field, key }
  })
}

/** The file's exercises, each of them once: the first spelling stands. */
function described(file: BackupFile, document: SyncDocument): ExerciseRecord[] {
  const records = new Map<string, ExerciseRecord>()
  for (const record of file.exercises ?? []) {
    const id = identity(record.name, record.catalogKey)
    if (exerciseKey(record.name) !== '' && !records.has(id)) records.set(id, { ...record, fields: withKeys(record.fields) })
  }
  // One the catalog here does not have gives way to the user's own of its name.
  return [...records.values()].filter(
    ({ name, catalogKey }) => catalogKey === undefined || document.catalog.exercises[catalogKey] !== undefined || !records.has(identity(name, undefined)),
  )
}

export function planImport(document: SyncDocument, file: BackupFile, choice: ImportChoice): ImportPlan {
  const records = described(file, document)
  const ids = new Set(records.map(({ name, catalogKey }) => identity(name, catalogKey)))
  const workouts = choice.workouts ? (file.workouts ?? []).filter(({ id }) => !document.workouts[id]) : []
  const templates = choice.templates ? (file.templates ?? []).filter(({ id }) => !document.templates[id]) : []
  const entries = [...workouts, ...templates].flatMap(({ exercises }) => exercises)
  const all = [...(file.workouts ?? []), ...(file.templates ?? [])].flatMap(({ exercises }) => exercises)

  const here = (ref: ExerciseRef): Here => {
    const { photo: _, ...exercise } = { photo: undefined, ...(ref.own !== undefined ? document.exercises[ref.own]! : document.catalog.exercises[ref.catalog]!) }
    return { ref, exercise: { ...exercise, catalogKey: ref.catalog } }
  }
  const own = Object.keys(document.exercises).sort().map((id) => here({ own: id }).exercise)

  const questions: Question[] = []
  const item = (record: ExerciseRecord): Item => {
    const id = identity(record.name, record.catalogKey)
    let ref = meant(document, record.name, record.catalogKey)
    // In a file that has both, an own exercise is not the catalog's of its
    // name but the user's version of it, and new here.
    if (record.catalogKey === undefined && ref?.catalog !== undefined && ids.has(identity(record.name, ref.catalog))) ref = undefined
    if (!ref) return { id, record, comes: 'new' }
    const found = here(ref)
    if (ref.own !== undefined) {
      const reason = misfit(record, found.exercise)
      if (reason) return { id, record, comes: 'another', here: found, reason, becomes: ownPlace(record, own).name }
      return { id, record, comes: logsTheSame(record, found.exercise) ? 'same' : 'merge', here: found }
    }
    // Under one key it is one exercise, and how that is trained is the catalog's.
    const theirs = record.catalogKey === ref.catalog ? { ...record, sides: found.exercise.sides } : record
    const fit = catalogFit(theirs, found.exercise)
    if (fit.result === 'not') return { id, record, comes: 'own', here: found, reason: fit.reason }
    if (fit.result === 'fits') return { id, record, comes: isFiledOtherwise(record, found.exercise) ? 'catalog' : 'same', here: found }
    questions.push(aboutExercise(id, record, fit.places, found.exercise, all.filter((entry) => identity(entry.exercise, entry.catalogKey) === id)))
    return { id, record, comes: 'asked', here: found, places: fit.places }
  }

  const needed = new Set<string>()
  if (!choice.exercises) {
    for (const { exercise, catalogKey } of entries) {
      const id = identity(exercise, catalogKey)
      const isHere = catalogKey === undefined ? Object.values(document.exercises).some(({ name }) => identity(name, undefined) === id) : document.catalog.exercises[catalogKey] !== undefined
      if (ids.has(id)) needed.add(id)
      else if (!isHere) for (const { name, catalogKey: key } of records) if (exerciseKey(name) === exerciseKey(exercise)) needed.add(identity(name, key))
    }
  }
  const items = records.filter(({ name, catalogKey }) => choice.exercises || needed.has(identity(name, catalogKey))).map(item)
  const byId = new Map(items.map((one) => [one.id, one]))

  // What was logged under a catalog exercise with a value it may have a field for.
  const logged = new Map<string, { catalog: Shaped; entries: { entry: EntryRecord; fit: EntryFit }[] }>()
  for (const entry of entries) {
    const target = catalogTarget(entry, byId.get(identity(entry.exercise, entry.catalogKey)), document, choice)
    if (!target) continue
    const fit = entryFit(entry.sets, target.exercise.fields, target.source, target.keyRewrite, entry.catalogKey === undefined)
    if (!fit.places.some(({ place }) => place === 'maybe') || fit.places.some(({ place }) => place === 'nowhere')) continue
    if (!logged.has(target.key)) logged.set(target.key, { catalog: target.exercise, entries: [] })
    logged.get(target.key)!.entries.push({ entry, fit })
  }
  for (const [key, { catalog, entries }] of logged) {
    const question = aboutLogged(key, catalog, entries)
    if (question) questions.push(question)
  }
  return { items, questions, ownNames: own.map(({ name }) => name) }
}

/** The catalog exercise an entry of the file hangs on as long as its values fit; nothing where it is one of the user's own. */
function catalogTarget(entry: EntryRecord, item: Item | undefined, document: SyncDocument, choice: ImportChoice) {
  const at = (key: string, source: Field[] = []) => {
    const exercise = document.catalog.exercises[key]!
    return { key, exercise, source, keyRewrite: sureRewrite(source, exercise.fields) }
  }
  if (item) {
    if (item.comes !== 'same' && (item.comes !== 'catalog' || choice.keepsOwn?.includes(item.id))) return undefined
    return item.here.ref.catalog === undefined ? undefined : at(item.here.ref.catalog, item.record.fields)
  }
  const key = meant(document, entry.exercise, entry.catalogKey)?.catalog
  return key === undefined ? undefined : at(key)
}

/** The keys of `fields` → those of the fields that are surely them. */
export function sureRewrite(fields: Field[], target: Field[]): Map<string, string> {
  const places = fieldFit(fields, target)
  return new Map(fields.flatMap(({ key }, index) => (places[index]!.place === 'sure' ? [[key, places[index]!.keys[0]!] as const] : [])))
}

/** Whether the two log the same fields, in whatever order, as many of each. */
function logsTheSame(record: Shaped, here: Shaped): boolean {
  const fields = (exercise: Shaped) => exercise.fields.map(shape).sort().join('\n')
  return fields(record) === fields(here)
}

/** Whether category or muscles are other ones. No muscles in the file means not filed yet there. */
export function isFiledOtherwise(record: ExerciseRecord, here: Omit<ExerciseRecord, 'photo'>): boolean {
  const filed = (names: string[] = []) => [...new Set(names)].sort().join()
  return exerciseKey(here.category) !== exerciseKey(record.category)
    || (record.muscleGroupNames.length > 0
      && (filed(here.muscleGroupNames) !== filed(record.muscleGroupNames) || filed(here.secondaryMuscleGroupNames) !== filed(record.secondaryMuscleGroupNames)))
}

// MARK: Questions

/** The fields that may be one of the catalog's, each called so that it is found again: by title and kind, and where there are several of one by their order. */
function open(fields: Field[], places: Place[]): { id: string; field: Field; candidates: string[] }[] {
  const counted = new Map<string, number>()
  return fields.flatMap((field, index) => {
    const { place, keys } = places[index]!
    if (place !== 'maybe') return []
    const kind = shape(field)
    counted.set(kind, (counted.get(kind) ?? 0) + 1)
    return [{ id: `${kind}/${counted.get(kind)}`, field, candidates: keys }]
  })
}

function aboutExercise(id: string, record: ExerciseRecord, places: Place[], catalog: Shaped, entries: EntryRecord[]): Question {
  const asked = open(record.fields, places)
  return {
    id: `exercise/${id}`, about: 'exercise', name: catalog.name,
    fields: asked.map(({ id, field, candidates }) => ({
      id, label: field.label, type: field.type, example: example(field, entries), candidates: catalog.fields.filter(({ key }) => candidates.includes(key)),
    })),
    together: [asked.map(({ id }) => id)],
  }
}

export const loggedQuestion = (catalogKey: string) => `logged/${catalogKey}`

/**
 * One question for everything logged under a catalog exercise. A field is
 * asked about with what it may be in every entry that has it; an entry that
 * this leaves without an answer is not in it, and becomes the user's own.
 */
function aboutLogged(key: string, catalog: Shaped, entries: { entry: EntryRecord; fit: EntryFit }[]): Question | undefined {
  let found: Asked[] = []
  let together: string[][] = []
  for (const { entry, fit } of entries) {
    const asked = open(fit.logged.fields, fit.places)
    const next = [...found]
    for (const { id, field, candidates } of asked) {
      const index = next.findIndex((other) => other.id === id)
      const known = next[index]
      const one: Asked = {
        id, label: known?.label ?? field.label, type: field.type, example: known?.example ?? example(field, [entry]),
        candidates: (known?.candidates ?? catalog.fields).filter((other) => candidates.includes(other.key)),
      }
      if (known) next[index] = one
      else next.push(one)
    }
    const groups = [...together, asked.map(({ id }) => id)]
    if (!groups.every((group) => canAll(next.filter(({ id }) => group.includes(id))))) continue
    found = next
    together = groups
  }
  return found.length === 0 ? undefined : { id: loggedQuestion(key), about: 'logged', name: catalog.name, fields: found, together }
}

/** Whether each can have one of its candidates for itself. */
function canAll([first, ...rest]: Asked[], taken: string[] = []): boolean {
  return !first || first.candidates.some(({ key }) => !taken.includes(key) && canAll(rest, [...taken, key]))
}

function example(field: Field, entries: EntryRecord[]): string | undefined {
  const filled = entries.flatMap(({ sets }) => sets).flatMap(({ values }) => values).filter((value) => !isEmpty(value))
  const value = filled.find((one) => valueId(one) === valueId(field)) ?? filled.find((one) => shape(one) === shape(field))
  return value && shown(value)
}

function shown({ type, text, number }: ValueRecord): string {
  if (number == null) return text?.trim() ?? ''
  return type === 'time' ? duration(number) : number.toLocaleString(undefined, { useGrouping: false, maximumFractionDigits: 20 })
}

/** What a field may still be, with the others picked as they are. */
export function candidatesOf(question: Question, field: Asked, picked: Record<string, string>): Field[] {
  const others = question.together.filter((group) => group.includes(field.id)).flat().filter((id) => id !== field.id)
  const taken = others.map((id) => picked[id])
  return field.candidates.filter(({ key }) => !taken.includes(key))
}

/** The answer "the catalog's", as far as there is nothing to choose. */
export function catalogsAnswer(question: Question): Record<string, string> {
  const picked: Record<string, string> = {}
  for (;;) {
    const sure = question.fields.find((field) => picked[field.id] === undefined && candidatesOf(question, field, picked).length === 1)
    if (!sure) return picked
    picked[sure.id] = candidatesOf(question, sure, picked)[0]!.key
  }
}

export function isSettled(question: Question, answer: Answer | undefined): boolean {
  if (answer === undefined || answer === 'own') return answer === 'own'
  return question.fields.every((field) => candidatesOf(question, field, answer).some(({ key }) => key === answer[field.id]))
}

/** Where the fields go by an answer that is one; nothing where it is none, or says nothing of one of them. */
export function answered(question: Question | undefined, answer: Answer | undefined, fields: Field[], places: Place[]): Map<string, string> | undefined {
  if (!question || answer === undefined || answer === 'own' || !isSettled(question, answer)) return undefined
  const rewrite = new Map(fields.flatMap(({ key }, index) => (places[index]!.place === 'sure' ? [[key, places[index]!.keys[0]!] as const] : [])))
  const asked = open(fields, places)
  if (rewrite.size + asked.length !== fields.length) return undefined
  for (const { id, field, candidates } of asked) {
    const key = answer[id]
    if (key === undefined || !candidates.includes(key) || [...rewrite.values()].includes(key)) return undefined
    rewrite.set(field.key, key)
  }
  return rewrite
}

/** The questions still without an answer. */
export function openQuestions({ questions }: ImportPlan, { answers }: ImportChoice): Question[] {
  return questions.filter((question) => !isSettled(question, answers?.[question.id]))
}

/** Why an exercise of the file cannot come in as `name`: one name is one own exercise, those that come in with it counted. */
export function refusal({ items, ownNames }: ImportPlan, { keepsOwn, renames }: ImportChoice, id: string, name: string): string | undefined {
  const key = exerciseKey(name)
  if (key === '') return 'The exercise needs a name.'
  const arriving = items.flatMap((item) => {
    if (item.id === id) return []
    switch (item.comes) {
      case 'new': case 'own': case 'asked': return [item.record.name]
      case 'catalog': return keepsOwn?.includes(item.id) ? [item.record.name] : []
      case 'another': return [item.becomes]
      case 'merge': return renames?.[item.id] === undefined ? [] : [renames[item.id]!]
      case 'same': return []
    }
  })
  return [...ownNames, ...arriving].some((other) => exerciseKey(other) === key) ? 'There is an exercise of this name already.' : undefined
}

/** The name an exercise gets that is not to be merged: the first that is free. */
export function suggestedName(plan: ImportPlan, choice: ImportChoice, { id, record }: Item): string {
  for (let number = 2; ; number += 1) {
    const name = `${record.name.trim()} (${number})`
    if (!refusal(plan, choice, id, name)) return name
  }
}

/** Whether nothing is left to say before the import. */
export function isDecided(plan: ImportPlan, choice: ImportChoice): boolean {
  return openQuestions(plan, choice).length === 0
    && plan.items.every(({ id, comes }) => comes !== 'merge' || choice.renames?.[id] === undefined || !refusal(plan, choice, id, choice.renames[id]!))
}

// MARK: In words

/** "Running has Avg. Pulse (e.g. 151). The catalog's Running has no field of that name." */
export function questionText({ name, fields }: Question): string {
  const named = fields.map(({ label, example }) => (example === undefined ? label : `${label} (e.g. ${example})`))
  return `${name} has ${list(named)}. The catalog's ${name} has no ${fields.length === 1 ? 'field of that name' : 'fields of those names'}.`
}

/** "Avg. Pulse becomes Heart Rate", as far as there is one answer. */
export function catalogText(question: Question): string {
  const picked = catalogsAnswer(question)
  const sure = question.fields.flatMap(({ id, label, candidates }) => {
    const to = candidates.find(({ key }) => key === picked[id])
    return to ? [`${label} becomes ${to.label}`] : []
  })
  const left = question.fields.filter(({ id }) => picked[id] === undefined).map(({ label }) => label)
  return list([...sure, ...(left.length > 0 ? [`${sure.length === 0 ? 'You' : 'you'} pick the ${left.length === 1 ? 'field' : 'fields'} for ${list(left)}`] : [])])
}

/** "Avg. Pulse stays as it is" */
export function ownText({ fields }: Question): string {
  return `${list(fields.map(({ label }) => label))} ${fields.length === 1 ? 'stays as it is' : 'stay as they are'}`
}

/** Why the file's exercise does not go into the one here (`Misfit.text`). */
export function reasonText(reason: Misfit, name: string, isCatalogs: boolean): string {
  const here = isCatalogs ? `the catalog's ${name}` : `your ${name}`
  switch (reason.kind) {
    case 'sets': return `One of the two has sets and the other has none, so it cannot be ${here}.`
    case 'sides': return `One of the two is bilateral and the other unilateral, so it cannot be ${here}.`
    case 'fields': return `${list(reason.fields)} ${reason.fields.length === 1 ? 'has' : 'have'} no field in ${here}.`
    case 'tooManyFields': return `Together with ${here} it would have ${reason.count} fields, and 6 is the most an exercise can hold.`
  }
}
