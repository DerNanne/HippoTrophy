import {
  documentFormat,
  type CatalogExercise,
  type Entry,
  type Exercise,
  type Gym,
  type Machine,
  type Redirects,
  type SyncDocument,
  type Template,
  type Workout,
} from './document'
import { exerciseKey } from './training'

/**
 * Brings two versions of a document together, knowing the one both began
 * with: what this device holds, what the server holds, and the document the
 * server last gave this device.
 *
 * A record is the unit: a workout with all its sets wins or loses as a whole.
 * Which one wins is said once, in `table`.
 *
 * The app computes the same (`HippoTrophy/Sync/DocumentMerge.swift`, which
 * this follows function by function); the cases in `export/merge/` hold the
 * two together. Nothing given is changed: what comes out shares what it did
 * not have to touch.
 */

export type Side = 'own' | 'server'

/** What the merge did that somebody may want to be told. Records are named `<kind>/<id>`. */
export interface MergeReport {
  /** What only the server had done since the base, taken as it is. */
  serverCreated: string[]
  serverChanged: string[]
  serverDeleted: string[]
  /** Records both sides changed, or both made, each its own way. */
  conflicts: { record: string; winner: Side }[]
  /** Records one side deleted and the other changed: they stay. */
  kept: { record: string; deletedBy: Side }[]
  /** Two records under one name, made one. */
  folded: { record: string; into: string }[]
  /** Two exercises under one name that log different things: the second goes by another. */
  renamed: { record: string; name: string }[]
}

export class MergeError extends Error {
  constructor(
    readonly kind: 'redirectCycle' | 'unnamedEntry',
    /** The record a redirect cycle begins at, or the entry without a name. */
    readonly record: string,
  ) {
    super(kind === 'redirectCycle' ? `A redirect leads back to ${record}.` : `Entry ${record} has no name.`)
  }
}

export function emptyReport(): MergeReport {
  return { serverCreated: [], serverChanged: [], serverDeleted: [], conflicts: [], kept: [], folded: [], renamed: [] }
}

export function mergeDocuments(
  base: SyncDocument,
  own: SyncDocument,
  server: SyncDocument,
): { result: SyncDocument; report: MergeReport } {
  const report = emptyReport()

  // 1. Where ids went, as all three know it.
  let redirects = resolved(union([base.redirects, own.redirects, server.redirects]))

  // 2. Master data, each record by the table.
  const wentInto = (table: Record<string, unknown>) => (id: string) => table[id] !== undefined
  const never = () => false
  const machines = table('machines', base.machines, own.machines, server.machines, own.stamps.machines, server.stamps.machines, wentInto(redirects.machines), report)
  // A gym lists machines: one that went into another earlier is that other
  // one in all three, before anybody compares.
  const known = redirects.machines
  const gyms = table('gyms', listing(base.gyms, known), listing(own.gyms, known), listing(server.gyms, known), own.stamps.gyms, server.stamps.gyms, wentInto(redirects.gyms), report)
  const exercises = table('exercises', base.exercises, own.exercises, server.exercises, own.stamps.exercises, server.stamps.exercises, wentInto(redirects.exercises), report)
  const settings = table('catalogSettings', base.catalogSettings, own.catalogSettings, server.catalogSettings, own.stamps.catalogSettings, server.stamps.catalogSettings, never, report)
  // The catalog is no record: the newest app's stands.
  const catalog = own.catalog.writtenByBuild > server.catalog.writtenByBuild ? own.catalog : server.catalog

  // 3. One name, one record.
  foldMachines(machines, redirects, report)
  redirects = resolved(redirects)
  stand(gyms, machines.records, redirects)
  foldGyms(gyms, redirects, report)
  foldExercises(exercises, redirects, report)
  redirects = resolved(redirects)

  // 4. The three say the same thing the same way: references follow the
  // redirects, names follow the exercises and the catalog there are now.
  // What that changes in a record is no change of anybody's.
  const normalizer = new Normalizer(exercises.records, catalog.exercises, redirects, base, own, server)
  const b = normalizer.sessions(base)
  const e = normalizer.sessions(own)
  const s = normalizer.sessions(server)

  // 5. Templates, workouts, what was measured, the shelf.
  const templates = table('templates', b.templates, e.templates, s.templates, own.stamps.templates, server.stamps.templates, never, report)
  const workouts = table('workouts', b.workouts, e.workouts, s.workouts, own.stamps.workouts, server.stamps.workouts, never, report)
  const measurements = table('measurements', base.measurements, own.measurements, server.measurements, own.stamps.measurements, server.stamps.measurements, never, report)
  const order = value('templateOrder', base.templateOrder, own.templateOrder, server.templateOrder, own.stamps.templateOrder, server.stamps.templateOrder, report)

  const result: SyncDocument = {
    syncFormat: documentFormat,
    exercises: exercises.records,
    machines: machines.records,
    gyms: gyms.records,
    templates: templates.records,
    templateOrder: order.value,
    workouts: workouts.records,
    measurements: measurements.records,
    catalog,
    catalogSettings: settings.records,
    redirects,
    stamps: {
      exercises: exercises.stamps,
      machines: machines.stamps,
      gyms: gyms.stamps,
      templates: templates.stamps,
      workouts: workouts.stamps,
      measurements: measurements.stamps,
      catalogSettings: settings.stamps,
      ...(order.stamp !== undefined ? { templateOrder: order.stamp } : {}),
    },
    // What got to the server, the server knows.
    writes: server.writes,
  }

  // 6. What has to hold of any document.
  settle(result, report)
  return { result, report }
}

// MARK: The table

/** The records of one kind, with their stamps. */
interface Merged<V> {
  records: Record<string, V>
  stamps: Record<string, string>
}

/**
 * Which version of every record stands:
 *
 * - both sides have the same: that one;
 * - only the server did something to it (made, changed, deleted): the server's;
 * - only this device did: this device's;
 * - both changed it, or both made it, each its own way: the one stamped
 *   later, the server's when the stamps are the same;
 * - one deleted it and the other changed it: the changed one stays — unless
 *   it went into another record, then it is gone.
 */
function table<V>(
  kind: string,
  base: Record<string, V>,
  own: Record<string, V>,
  server: Record<string, V>,
  ownStamps: Record<string, string>,
  serverStamps: Record<string, string>,
  wentElsewhere: (id: string) => boolean,
  report: MergeReport,
): Merged<V> {
  const merged: Merged<V> = { records: {}, stamps: {} }
  const ids = [...new Set([...Object.keys(base), ...Object.keys(own), ...Object.keys(server)])].sort()
  for (const id of ids) {
    const [b, e, s] = [base[id], own[id], server[id]]
    const record = `${kind}/${id}`
    let winner: Side
    if (same(e, s)) {
      winner = 'server'
    } else if (same(e, b)) {
      winner = 'server'
      if (b === undefined) report.serverCreated.push(record)
      else if (s === undefined) report.serverDeleted.push(record)
      else report.serverChanged.push(record)
    } else if (same(s, b)) {
      winner = 'own'
    } else if (e !== undefined && s !== undefined) {
      winner = isLater(ownStamps[id], serverStamps[id]) ? 'own' : 'server'
      report.conflicts.push({ record, winner })
    } else if (wentElsewhere(id)) {
      continue
    } else {
      winner = e === undefined ? 'server' : 'own'
      report.kept.push({ record, deletedBy: e === undefined ? 'own' : 'server' })
    }
    const taken = winner === 'own' ? e : s
    if (taken === undefined) continue
    merged.records[id] = taken
    // The server's stamp where both have the same: a document that says
    // nothing new is not written again.
    const stamp = winner === 'own' ? ownStamps[id] : (serverStamps[id] ?? (same(e, s) ? ownStamps[id] : undefined))
    if (stamp !== undefined) merged.stamps[id] = stamp
  }
  return merged
}

/** The same table for the one value that is no record: the order of the shelf. */
function value<V>(
  name: string,
  base: V,
  own: V,
  server: V,
  ownStamp: string | undefined,
  serverStamp: string | undefined,
  report: MergeReport,
): { value: V; stamp: string | undefined } {
  if (same(own, server)) return { value: server, stamp: serverStamp ?? ownStamp }
  if (same(own, base)) {
    report.serverChanged.push(name)
    return { value: server, stamp: serverStamp }
  }
  if (same(server, base)) return { value: own, stamp: ownStamp }
  const winner: Side = isLater(ownStamp, serverStamp) ? 'own' : 'server'
  report.conflicts.push({ record: name, winner })
  return winner === 'own' ? { value: own, stamp: ownStamp } : { value: server, stamp: serverStamp }
}

/**
 * A record without a stamp is older than any with one. Moments are written
 * in UTC to the second, so the later one is the greater text.
 */
export function isLater(stamp: string | undefined, other: string | undefined): boolean {
  if (stamp === undefined) return false
  if (other === undefined) return true
  return stamp > other
}

/**
 * Whether two records say the same: compared as what they are, never as
 * text. What is not there and what is `undefined` are the same.
 */
export function same(a: unknown, b: unknown): boolean {
  if (a === b) return true
  if (typeof a !== 'object' || typeof b !== 'object' || a === null || b === null) return false
  if (Array.isArray(a) || Array.isArray(b)) {
    if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false
    return a.every((item, index) => same(item, b[index]))
  }
  const [left, right] = [a as Record<string, unknown>, b as Record<string, unknown>]
  for (const key of new Set([...Object.keys(left), ...Object.keys(right)])) {
    if (!same(left[key], right[key])) return false
  }
  return true
}

/** The gyms with their machines under the ids they have now. */
function listing(gyms: Record<string, Gym>, redirects: Record<string, string>): Record<string, Gym> {
  if (Object.keys(redirects).length === 0) return gyms
  return Object.fromEntries(
    Object.entries(gyms).map(([id, gym]) => [id, { ...gym, machines: [...new Set(gym.machines.map((m) => redirects[m] ?? m))].sort() }]),
  )
}

// MARK: Redirects

/**
 * Every redirect any of them has. Where two say different things about one
 * id, the one that sorts first stands — whichever side it came from, so both
 * sides choose the same.
 */
export function union(tables: Redirects[]): Redirects {
  const all: Redirects = { exercises: {}, gyms: {}, machines: {} }
  const text = (redirect: Redirects['exercises'][string]) =>
    (redirect.into.own !== undefined ? `own/${redirect.into.own}` : `catalog/${redirect.into.catalog}`) +
    '|' +
    redirect.fields.map((move) => `${move.from}>${move.to ?? ''}`).join(',')
  for (const table of tables) {
    for (const [id, target] of Object.entries(table.gyms)) {
      const known = all.gyms[id]
      all.gyms[id] = known !== undefined && known < target ? known : target
    }
    for (const [id, target] of Object.entries(table.machines)) {
      const known = all.machines[id]
      all.machines[id] = known !== undefined && known < target ? known : target
    }
    for (const [id, redirect] of Object.entries(table.exercises)) {
      const known = all.exercises[id]
      if (known !== undefined && text(known) <= text(redirect)) continue
      all.exercises[id] = redirect
    }
  }
  return all
}

/** Every redirect led to its end: `A → B` and `B → C` are `A → C`. */
export function resolved(redirects: Redirects): Redirects {
  const ends: Redirects = {
    exercises: { ...redirects.exercises },
    gyms: followed(redirects.gyms, 'gyms'),
    machines: followed(redirects.machines, 'machines'),
  }
  for (const id of Object.keys(redirects.exercises).sort()) {
    let redirect = redirects.exercises[id]!
    const passed = new Set([id])
    for (;;) {
      const target = redirect.into.own
      const next = target === undefined ? undefined : redirects.exercises[target]
      if (target === undefined || next === undefined) break
      if (passed.has(target)) throw new MergeError('redirectCycle', `exercises/${id}`)
      passed.add(target)
      redirect = { into: next.into, fields: chained(redirect.fields, next.fields) }
    }
    ends.exercises[id] = redirect
  }
  return ends
}

function followed(table: Record<string, string>, kind: string): Record<string, string> {
  const ends = { ...table }
  for (const id of Object.keys(table).sort()) {
    let target = table[id]!
    const passed = new Set([id])
    for (let next = table[target]; next !== undefined; next = table[target]) {
      if (passed.has(target)) throw new MergeError('redirectCycle', `${kind}/${id}`)
      passed.add(target)
      target = next
    }
    ends[id] = target
  }
  return ends
}

type FieldMove = { from: string; to?: string }

/** Where the fields of the first exercise end up after two moves. */
function chained(first: FieldMove[], second: FieldMove[]): FieldMove[] {
  const onward = new Map<string, string>()
  for (const move of second) {
    if (move.to !== undefined && !onward.has(move.from)) onward.set(move.from, move.to)
  }
  return first.map((move) => {
    const between = move.to ?? move.from
    const end = onward.get(between) ?? between
    return end === move.from ? { from: move.from } : { from: move.from, to: end }
  })
}

// MARK: One name, one record

/**
 * Two machines of one name are one machine: the one with the greater id
 * goes into the other, which takes its photo if it has none.
 */
function foldMachines(machines: Merged<Machine>, redirects: Redirects, report: MergeReport) {
  const byName = new Map<string, string>()
  for (const id of Object.keys(machines.records).sort()) {
    const machine = machines.records[id]!
    const keeper = byName.get(exerciseKey(machine.name))
    const kept = keeper === undefined ? undefined : machines.records[keeper]
    if (keeper === undefined || kept === undefined) {
      byName.set(exerciseKey(machine.name), id)
      continue
    }
    if (kept.photo === undefined && machine.photo !== undefined) {
      machines.records[keeper] = { ...kept, photo: machine.photo }
    }
    delete machines.records[id]
    delete machines.stamps[id]
    redirects.machines[id] = keeper
    report.folded.push({ record: `machines/${id}`, into: keeper })
  }
}

/**
 * The machines of every gym as they are now: those that went into another
 * under that one, none that is gone, each once.
 */
function stand(gyms: Merged<Gym>, machines: Record<string, Machine>, redirects: Redirects) {
  for (const [id, gym] of Object.entries(gyms.records)) {
    const standing = [...new Set(gym.machines.map((m) => redirects.machines[m] ?? m).filter((m) => machines[m] !== undefined))].sort()
    if (!same(standing, gym.machines)) gyms.records[id] = { ...gym, machines: standing }
  }
}

/** Two gyms of one name are one gym, with the machines of both. */
function foldGyms(gyms: Merged<Gym>, redirects: Redirects, report: MergeReport) {
  const byName = new Map<string, string>()
  for (const id of Object.keys(gyms.records).sort()) {
    const gym = gyms.records[id]!
    const keeper = byName.get(exerciseKey(gym.name))
    const kept = keeper === undefined ? undefined : gyms.records[keeper]
    if (keeper === undefined || kept === undefined) {
      byName.set(exerciseKey(gym.name), id)
      continue
    }
    gyms.records[keeper] = { ...kept, machines: [...new Set([...kept.machines, ...gym.machines])].sort() }
    delete gyms.records[id]
    delete gyms.stamps[id]
    redirects.gyms[id] = keeper
    report.folded.push({ record: `gyms/${id}`, into: keeper })
  }
}

/**
 * Two own exercises of one name are one exercise if they log the same
 * things: then what was logged with the one is the other's, field by field.
 * If they do not, both stay, and the second one says so in its name —
 * nobody can tell here which values would mean what.
 */
function foldExercises(exercises: Merged<Exercise>, redirects: Redirects, report: MergeReport) {
  const taken = new Set(Object.values(exercises.records).map((exercise) => exerciseKey(exercise.name)))
  const byName = new Map<string, string>()
  for (const id of Object.keys(exercises.records).sort()) {
    const exercise = exercises.records[id]!
    const keeper = byName.get(exerciseKey(exercise.name))
    const kept = keeper === undefined ? undefined : exercises.records[keeper]
    if (keeper === undefined || kept === undefined) {
      byName.set(exerciseKey(exercise.name), id)
      continue
    }
    const moves = fieldMoves(exercise, kept)
    if (moves === undefined) {
      const plain = exercise.name.trim()
      let number = 2
      while (taken.has(exerciseKey(`${plain} ${number}`))) number += 1
      const name = `${plain} ${number}`
      taken.add(exerciseKey(name))
      byName.set(exerciseKey(name), id)
      exercises.records[id] = { ...exercise, name }
      report.renamed.push({ record: `exercises/${id}`, name })
      continue
    }
    if (kept.photo === undefined && exercise.photo !== undefined) {
      exercises.records[keeper] = { ...kept, photo: exercise.photo }
    }
    delete exercises.records[id]
    delete exercises.stamps[id]
    redirects.exercises[id] = { into: { own: keeper }, fields: moves }
    report.folded.push({ record: `exercises/${id}`, into: keeper })
  }
}

/**
 * Where each field of one exercise goes on another that logs the same: to
 * the first field of its title and type that no other field went to.
 * Nothing where the two differ — in whether they have sets, or in a field
 * one has and the other lacks.
 */
function fieldMoves(source: Exercise, target: Exercise): FieldMove[] | undefined {
  if (source.tracksSets !== target.tracksSets || source.fields.length !== target.fields.length) return undefined
  const used = new Set<string>()
  const moves: FieldMove[] = []
  for (const field of source.fields) {
    const match = target.fields.find(
      (candidate) => !used.has(candidate.key) && exerciseKey(candidate.label) === exerciseKey(field.label) && candidate.type === field.type,
    )
    if (match === undefined) return undefined
    used.add(match.key)
    moves.push({ from: field.key, to: match.key })
  }
  return moves
}

// MARK: Normalizing

/**
 * The templates and workouts of one of the three documents, said the way the
 * result says things. Done to all three alike, a merge of two exercises or a
 * catalog that renamed one is no difference between them — so it never looks
 * like somebody's change, and never beats one.
 */
class Normalizer {
  /** The own exercises by name: where an entry goes whose catalog exercise the catalog let go. */
  private readonly ownByName = new Map<string, string>()
  /** What an own exercise that is gone was called: in the base, or else on the server, or else here. */
  private readonly lastNames = new Map<string, string>()

  constructor(
    private readonly exercises: Record<string, Exercise>,
    private readonly catalog: Record<string, CatalogExercise>,
    private readonly redirects: Redirects,
    base: SyncDocument,
    own: SyncDocument,
    server: SyncDocument,
  ) {
    for (const id of Object.keys(exercises).sort().reverse()) {
      this.ownByName.set(exerciseKey(exercises[id]!.name), id)
    }
    for (const document of [own, server, base]) {
      for (const [id, exercise] of Object.entries(document.exercises)) this.lastNames.set(id, exercise.name)
    }
  }

  sessions(document: SyncDocument): { templates: Record<string, Template>; workouts: Record<string, Workout> } {
    const session = <S extends Template | Workout>(record: S): S => {
      const changed = { ...record, exercises: record.exercises.map((entry) => this.entry(entry, document)) }
      if (record.gym !== undefined) changed.gym = this.redirects.gyms[record.gym] ?? record.gym
      return changed
    }
    return {
      templates: Object.fromEntries(Object.entries(document.templates).map(([id, template]) => [id, session(template)])),
      workouts: Object.fromEntries(Object.entries(document.workouts).map(([id, workout]) => [id, session(workout)])),
    }
  }

  private entry(original: Entry, document: SyncDocument): Entry {
    const entry: Entry = { ...original }
    if (entry.machine !== undefined) entry.machine = this.redirects.machines[entry.machine] ?? entry.machine

    // An exercise that went into another: the entry is that one's now, its
    // values under the fields they were moved to. What it was called is said
    // again only if nobody knows the other one.
    let formerName: string | undefined
    const from = entry.exercise.own
    const redirect = from === undefined ? undefined : this.redirects.exercises[from]
    if (from !== undefined && redirect !== undefined) {
      formerName = entry.name ?? document.exercises[from]?.name ?? this.lastNames.get(from)
      entry.exercise = redirect.into
      delete entry.name
      const keys = new Map<string, string>()
      for (const move of redirect.fields) {
        if (move.to !== undefined && !keys.has(move.from)) keys.set(move.from, move.to)
      }
      if (keys.size > 0) {
        entry.sets = entry.sets.map((set) => ({
          ...set,
          values: set.values.map((value) => {
            const key = keys.get(value.key)
            return key === undefined ? value : { ...value, key }
          }),
        }))
      }
    }

    if (entry.exercise.own !== undefined) {
      const id = entry.exercise.own
      const exercise = this.exercises[id]
      if (exercise !== undefined) {
        // The exercise says its name; the entry says one only where it goes
        // by another.
        if (entry.name === exercise.name) delete entry.name
      } else if (entry.name === undefined) {
        // The exercise is gone: the entry keeps what it was called.
        const name = document.exercises[id]?.name ?? this.lastNames.get(id) ?? formerName
        if (name === undefined) throw new MergeError('unnamedEntry', entry.id)
        entry.name = name
      }
    } else {
      const known = this.catalog[entry.exercise.catalog]
      if (known !== undefined) {
        // What the catalog calls it today: a rename there is not a change to
        // a hundred workouts.
        entry.name = known.name
      } else {
        // The catalog let it go. It is the user's own again if there is one
        // of that name; else it keeps its name.
        const name = entry.name ?? formerName
        if (name === undefined) throw new MergeError('unnamedEntry', entry.id)
        const own = this.ownByName.get(exerciseKey(name))
        if (own !== undefined) {
          entry.exercise = { own }
          if (this.exercises[own]?.name === name) delete entry.name
          else entry.name = name
        } else {
          entry.name = name
        }
      }
    }
    return entry
  }
}

// MARK: What has to hold

/**
 * A gym, a machine or a workout that is gone takes nothing with it but what
 * pointed at it; the shelf lists every template on it once.
 */
function settle(result: SyncDocument, report: MergeReport) {
  const forget = <S extends Template | Workout>(record: S): S => {
    const gymGone = record.gym !== undefined && result.gyms[record.gym] === undefined
    const machineGone = (entry: Entry) => entry.machine !== undefined && result.machines[entry.machine] === undefined
    if (!gymGone && !record.exercises.some(machineGone)) return record
    const changed = {
      ...record,
      exercises: record.exercises.map((entry) => {
        if (!machineGone(entry)) return entry
        const without = { ...entry }
        delete without.machine
        return without
      }),
    }
    if (gymGone) delete changed.gym
    return changed
  }
  for (const [id, template] of Object.entries(result.templates)) result.templates[id] = forget(template)
  for (const [id, workout] of Object.entries(result.workouts)) result.workouts[id] = forget(workout)

  result.templateOrder = shelved(result.templateOrder, result)

  // What was measured goes with its workout, whatever the table said of it
  // alone — and the report says nothing of what is not there.
  const orphaned = new Set(Object.keys(result.measurements).filter((id) => result.workouts[id] === undefined).map((id) => `measurements/${id}`))
  if (orphaned.size > 0) {
    result.measurements = only(result.measurements, result.workouts)
    report.serverCreated = report.serverCreated.filter((record) => !orphaned.has(record))
    report.serverChanged = report.serverChanged.filter((record) => !orphaned.has(record))
    report.conflicts = report.conflicts.filter((conflict) => !orphaned.has(conflict.record))
    report.kept = report.kept.filter((kept) => !orphaned.has(kept.record))
  }

  result.stamps.exercises = only(result.stamps.exercises, result.exercises)
  result.stamps.machines = only(result.stamps.machines, result.machines)
  result.stamps.gyms = only(result.stamps.gyms, result.gyms)
  result.stamps.templates = only(result.stamps.templates, result.templates)
  result.stamps.workouts = only(result.stamps.workouts, result.workouts)
  result.stamps.measurements = only(result.stamps.measurements, result.measurements)
  result.stamps.catalogSettings = only(result.stamps.catalogSettings, result.catalogSettings)
}

/**
 * The order of the shelf as it has to be: every template on it once, in the
 * order given. One that does not know stands first, as a new or restored
 * template does: the one changed last before the others.
 */
export function shelved(order: string[], { templates, stamps: { templates: stamps } }: SyncDocument): string[] {
  const onShelf = new Set(Object.keys(templates).filter((id) => templates[id]!.deletedAt === undefined))
  const listed = new Set(order.filter((id) => onShelf.has(id)))
  const unlisted = [...onShelf]
    .filter((id) => !listed.has(id))
    .sort((first, second) => {
      if (stamps[first] === stamps[second]) return first < second ? -1 : 1
      return isLater(stamps[first], stamps[second]) ? -1 : 1
    })
  return [...unlisted, ...listed]
}

/** The part of a table whose keys another table has. */
function only<V>(table: Record<string, V>, records: Record<string, unknown>): Record<string, V> {
  return Object.fromEntries(Object.entries(table).filter(([id]) => records[id] !== undefined))
}
