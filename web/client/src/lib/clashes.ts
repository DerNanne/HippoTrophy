import type { Entry, SyncDocument } from './document'
import { workoutLabel } from './contents'
import { isLater, same, type MergeReport } from './merge'

/**
 * A record a save here is about and another device changed as well, since the
 * page was loaded: only somebody can say which version they want. What
 * merges by itself is never asked about.
 */
export interface Clash {
  /** `<kind>/<id>`, as the merge names it. */
  record: string
  /** "Workout Push of Nov 13", "Gym Cellar". */
  title: string
  /** What is different from what the page showed; nothing for a record that is deleted. */
  here: string[]
  there: string[]
  deleted?: 'here' | 'there'
}

export type Choice = 'mine' | 'theirs'

/** The kinds a clash can be about; what was measured and the settings of catalog exercises nobody changes here. */
const kinds = { workouts: 'Workout', templates: 'Template', exercises: 'Exercise', machines: 'Machine', gyms: 'Gym' } as const
type Kind = keyof typeof kinds

function split(record: string): [kind: Kind, id: string] {
  const slash = record.indexOf('/')
  return [record.slice(0, slash) as Kind, record.slice(slash + 1)]
}

export function clashes(report: MergeReport, base: SyncDocument, own: SyncDocument, server: SyncDocument): Clash[] {
  const deletedBy = new Map(report.kept.map((kept) => [kept.record, kept.deletedBy]))
  return [...report.conflicts.map((conflict) => conflict.record), ...deletedBy.keys()]
    .filter((record) => split(record)[0] in kinds)
    .map((record) => {
      const side = deletedBy.get(record)
      return {
        record,
        title: title(record, own) ?? title(record, base) ?? title(record, server) ?? record,
        here: differences(record, base, own),
        there: differences(record, base, server),
        ...(side ? { deleted: side === 'own' ? 'here' : 'there' } : {}),
      }
    })
}

/**
 * The merge's base and own side once somebody has decided: mine is made as
 * if the other version had been on the page all along, theirs as if nothing
 * had been changed here. Merged again, neither is a clash.
 */
export function decided(
  choice: Choice, clashes: Clash[], { base, own, server }: { base: SyncDocument; own: SyncDocument; server: SyncDocument },
): { base: SyncDocument; own: SyncDocument } {
  let [nextBase, nextOwn] = [base, own]
  for (const { record } of clashes) {
    const [kind, id] = split(record)
    if (choice === 'mine') {
      nextBase = withRecord(nextBase, kind, id, server)
      const theirs = server.stamps[kind][id]
      if (nextOwn[kind][id] !== undefined && isLater(theirs, nextOwn.stamps[kind][id])) nextOwn = withStamp(nextOwn, kind, id, theirs)
    } else {
      nextOwn = withRecord(nextOwn, kind, id, base)
    }
  }
  return { base: nextBase, own: nextOwn }
}

/** One record as another document has it, or gone where that one lacks it. */
function withRecord(document: SyncDocument, kind: Kind, id: string, from: SyncDocument): SyncDocument {
  const { [id]: _, ...rest } = document[kind] as Record<string, unknown>
  const record = from[kind][id]
  const next = { ...document, [kind]: record === undefined ? rest : { ...rest, [id]: record } }
  return withStamp(next, kind, id, from.stamps[kind][id])
}

function withStamp(document: SyncDocument, kind: Kind, id: string, stamp: string | undefined): SyncDocument {
  const { [id]: _, ...rest } = document.stamps[kind]
  return { ...document, stamps: { ...document.stamps, [kind]: stamp === undefined ? rest : { ...rest, [id]: stamp } } }
}

function title(record: string, document: SyncDocument): string | undefined {
  const [kind, id] = split(record)
  const found = document[kind][id]
  if (!found) return undefined
  if (kind !== 'workouts') return `${kinds[kind]} ${found.name}`.trim()
  const { name, date } = document.workouts[id]!
  return workoutLabel(name || 'Workout', date)
}

// MARK: What differs

/**
 * What is different between two versions of one record, in a few words, in
 * the order the app shows these things (`HippoTrophy/Sync/SyncDifference.swift`).
 * Empty where one of the two does not have it.
 */
export function differences(record: string, from: SyncDocument, to: SyncDocument): string[] {
  const [kind, id] = split(record)
  const [one, other] = [from[kind][id], to[kind][id]]
  if (one === undefined || other === undefined) return []
  const words = (...fields: [word: string, ...keys: string[]][]) =>
    fields.filter(([, ...keys]) => keys.some((key) => !same(field(one, key), field(other, key)))).map(([word]) => word)
  switch (kind) {
    case 'workouts':
      return [
        ...words(['name', 'name'], ['date', 'date'], ['duration', 'durationSeconds'], ['gym', 'gym'], ['notes', 'notes']),
        ...entryDifferences(from.workouts[id]!.exercises, to.workouts[id]!.exercises),
        ...words(['Apple Health', 'healthImport']),
      ]
    case 'templates':
      return [
        ...words(['name', 'name'], ['day', 'plannedFor'], ['gym', 'gym'], ['notes', 'notes'], ['Recently Deleted', 'deletedAt']),
        ...entryDifferences(from.templates[id]!.exercises, to.templates[id]!.exercises),
      ]
    case 'exercises':
      return words(
        ['name', 'name'], ['category', 'category'], ['muscles', 'muscleGroupNames', 'secondaryMuscleGroupNames'],
        ['what is logged', 'fields', 'tracksSets', 'sides', 'offersAssistance'], ['rest', 'restSeconds'], ['photo', 'photo'],
      )
    case 'machines':
      return words(['name', 'name'], ['photo', 'photo'])
    case 'gyms':
      return words(['name', 'name'], ['machines', 'machines'])
  }
}

function field(record: object, key: string): unknown {
  return (record as Record<string, unknown>)[key]
}

function entryDifferences(old: Entry[], next: Entry[]): string[] {
  const kept = (entries: Entry[]) => entries.map(({ id, exercise }) => ({ id, exercise }))
  const before = new Map(old.map((entry) => [entry.id, entry]))
  const pairs = next.flatMap((entry) => (before.has(entry.id) ? [[before.get(entry.id)!, entry] as const] : []))
  /** All that is not its sets, nor which exercise it is. */
  const done = ({ sets: _, exercise: __, name: ___, ...rest }: Entry) => rest
  return [
    ...(same(kept(old), kept(next)) ? [] : ['exercises']),
    ...(pairs.some(([a, b]) => !same(a.sets, b.sets)) ? ['sets'] : []),
    ...(pairs.some(([a, b]) => !same(done(a), done(b))) ? ['how an exercise is done'] : []),
  ]
}

// MARK: In words

/** The whole of it in a sentence or two. */
export function clashText({ title, here, there, deleted }: Clash): string {
  const what = (words: string[]) => (words.length ? ` (${words.join(', ')})` : '')
  switch (deleted) {
    case 'here': return `${title} was changed on another device${what(there)} since this page was loaded. Here you deleted it.`
    case 'there': return `${title} was deleted on another device since this page was loaded. Here you changed it${what(here)}.`
    default: return `${title} was changed on another device${what(there)} since this page was loaded. Here you changed it too${what(here)}.`
  }
}

/** What the question is headed, and what its two buttons say. */
export function choiceTexts(clashes: Clash[]): Record<Choice | 'title', string> {
  if (clashes.every((clash) => clash.deleted === 'here')) return { title: 'Changed on Another Device', mine: 'Delete Anyway', theirs: 'Don’t Delete' }
  if (clashes.every((clash) => clash.deleted === 'there')) return { title: 'Deleted on Another Device', mine: 'Keep It', theirs: 'Delete It Here Too' }
  return { title: 'Changed on Another Device Too', mine: 'Keep My Version', theirs: 'Use the Other Version' }
}
