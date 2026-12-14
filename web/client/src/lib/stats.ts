import type { BackupFile, SetRecord, WorkoutRecord } from './backup'
import { number as formatNumber, weight as formatWeight, type Unit } from './format'
import { addDays, addMonths, dayKey, startOfDay, startOfWeek, type Zone } from './calendar'
import {
  assistanceKg, belongsInHistory, category, counts, entrySetCount, exercisesByIdentity, identity, isDone,
  logsWeightAndReps, loggedEntries, muscleGroups, reps, targets, weightKg, workoutSetCount,
  type Logged, type MuscleGroup, type Targets,
} from './training'
import { isBareStrengthTraining } from './measurements'

// MARK: - Activity

/**
 * The sets of each day trained, by `dayKey` — `ActivityGrid`'s counting.
 * With a category, only the sets of exercises filed under it
 * (`ActivityGrid.activity(of:in:)`); `''` is the exercises without one.
 */
export function activityByDay(file: BackupFile, zone: Zone, inCategory?: string): Map<string, number> {
  const exercises = exercisesByIdentity(file)
  const days = new Map<string, number>()
  for (const workout of file.workouts ?? []) {
    const count = inCategory === undefined ? workoutSetCount(workout) : setsIn(inCategory, workout, exercises)
    if (inCategory !== undefined && count === 0) continue
    const key = dayKey(new Date(workout.date), zone)
    days.set(key, (days.get(key) ?? 0) + count)
  }
  return days
}

function setsIn(inCategory: string, workout: WorkoutRecord, exercises: ReturnType<typeof exercisesByIdentity>): number {
  return workout.exercises
    .filter((entry) => (category(exercises.get(identity(entry.exercise, entry.catalogKey))?.category) ?? '') === inCategory)
    .reduce((sum, entry) => sum + entrySetCount(entry), 0)
}

/**
 * The workouts behind a category's days, by `dayKey`, earliest first —
 * `ActivityGrid.workouts(of:in:)`. Strength includes those of `bareStrengthDays`.
 */
export function workoutsByDay(file: BackupFile, zone: Zone, inCategory: string): Map<string, WorkoutRecord[]> {
  const exercises = exercisesByIdentity(file)
  const days = new Map<string, WorkoutRecord[]>()
  for (const workout of [...(file.workouts ?? [])].sort((a, b) => a.date.localeCompare(b.date))) {
    const bare = inCategory === 'Strength' && isBareStrengthTraining(workout)
    if (!bare && setsIn(inCategory, workout, exercises) === 0) continue
    const key = dayKey(new Date(workout.date), zone)
    days.set(key, [...(days.get(key) ?? []), workout])
  }
  return days
}

/** A run of week columns; a place outside a calendar year stays empty. */
export interface ActivityColumns {
  columns: (Date | undefined)[][]
  /** Which column a month's name stands over. */
  months: { column: number; first: Date }[]
}

/**
 * `ActivityYears`: the calendar years since `earliest`, newest first, each
 * with its own days only and a month named over the week of its first.
 */
export function activityYears(earliest: Date | undefined, today: Date, zone: Zone): (ActivityColumns & { year: number })[] {
  const yearOf = (date: Date) => Number(dayKey(date, zone).slice(0, 4))
  const last = yearOf(today)
  const first = Math.min(earliest ? yearOf(earliest) : last, last)
  return Array.from({ length: last - first + 1 }, (_, i) => {
    const year = last - i
    const newYear = zone === 'utc' ? new Date(Date.UTC(year, 0, 1)) : new Date(year, 0, 1)
    const columns: (Date | undefined)[][] = []
    const months: { column: number; first: Date }[] = []
    for (let week = startOfWeek(newYear, zone); yearOf(week) <= year; week = addDays(week, 7, zone)) {
      const days = Array.from({ length: 7 }, (_, d) => addDays(week, d, zone))
        .map((day) => (yearOf(day) === year ? day : undefined))
      const firstOfMonth = days.find((day) => day && dayKey(day, zone).endsWith('-01'))
      if (firstOfMonth) months.push({ column: columns.length, first: firstOfMonth })
      columns.push(days)
    }
    return { year, columns, months }
  })
}

/**
 * The days with strength training from Apple Health nobody logged a set of,
 * and how many: the day was trained all the same (`ActivityDay.bareWorkouts`).
 */
export function bareStrengthDays(file: BackupFile, zone: Zone): Map<string, number> {
  const days = new Map<string, number>()
  for (const workout of (file.workouts ?? []).filter(isBareStrengthTraining)) {
    const key = dayKey(new Date(workout.date), zone)
    days.set(key, (days.get(key) ?? 0) + 1)
  }
  return days
}

/** `QuartileLevel`: 0 for nothing, then 1 to 4 by quarter of the highest. */
export function quartileLevel(count: number, highest: number): number {
  if (count <= 0) return 0
  if (highest <= 1) return 4
  const ratio = count / highest
  return ratio < 0.25 ? 1 : ratio < 0.5 ? 2 : ratio < 0.75 ? 3 : 4
}

/** `HeatScale`: green to purple through yellow, orange and red; undefined for none at all. */
export function heatColor(share: number): string | undefined {
  if (share <= 0) return undefined
  const stops: [number, [number, number, number]][] = [
    [0, [0x34, 0xc7, 0x59]], [0.25, [0xff, 0xcc, 0x00]], [0.5, [0xff, 0x95, 0x00]],
    [0.75, [0xff, 0x3b, 0x30]], [1, [0xaf, 0x52, 0xde]],
  ]
  const s = Math.min(share, 1)
  for (let i = 1; i < stops.length; i++) {
    const [upperAt, upper] = stops[i]!
    if (s > upperAt) continue
    const [lowerAt, lower] = stops[i - 1]!
    const f = (s - lowerAt) / (upperAt - lowerAt)
    const mix = lower.map((c, k) => Math.round(c + (upper[k]! - c) * f))
    return `rgb(${mix.join(', ')})`
  }
  return 'rgb(175, 82, 222)'
}

// MARK: - Muscles

export interface MuscleSets {
  main: number
  secondary: number
}

/** `MuscleTargets.secondaryShare`: a set along the way counts half for the colour. */
export const secondaryShare = 0.5

function add(a: MuscleSets, b: MuscleSets): MuscleSets {
  return { main: a.main + b.main, secondary: a.secondary + b.secondary }
}

export function weighted(sets: MuscleSets): number {
  return sets.main + sets.secondary * secondaryShare
}

export const periods = ['all', 'year', 'sixMonths', 'threeMonths', 'month'] as const
export type Period = (typeof periods)[number]

export const periodNames: Record<Period, string> = {
  all: 'All Time', year: 'Last Year', sixMonths: 'Last 6 Months', threeMonths: 'Last 3 Months', month: 'Last Month',
}

const periodMonths: Record<Period, number | undefined> = {
  all: undefined, year: 12, sixMonths: 6, threeMonths: 3, month: 1,
}

/** `HeatMapPeriod.start`: the same day so many months ago, from its start; for all of it, the first workout's day. */
export function periodStart(period: Period, now: Date, firstWorkout: Date | undefined, zone: Zone): Date | undefined {
  const months = periodMonths[period]
  if (months == null) return firstWorkout && startOfDay(firstWorkout, zone)
  return addMonths(startOfDay(now, zone), -months, zone)
}

/**
 * `CategoryFilter`: the category names counted; `''` stands for exercises
 * without one, and for entries whose exercise is not in the file. Undefined
 * counts everything.
 */
export type Categories = Set<string> | undefined
export const standardCategories: Categories = new Set(['Strength'])

/** `MuscleGroupHistory`: the entries a muscle's numbers are counted from. */
export class MuscleHistory {
  readonly entries: Logged[]
  private readonly targetsByIdentity: Map<string, Targets>

  constructor(file: BackupFile, categories: Categories) {
    const exercises = exercisesByIdentity(file)
    this.targetsByIdentity = new Map([...exercises].map(([id, exercise]) => [id, targets(exercise)]))
    this.entries = loggedEntries(file).filter(({ entry, identity }) => {
      if (!belongsInHistory(entry)) return false
      if (!categories) return true
      return categories.has(category(exercises.get(identity)?.category) ?? '')
    })
  }

  targets(logged: Logged): Targets {
    return this.targetsByIdentity.get(logged.identity) ?? { primary: [], secondary: [] }
  }

  counted(logged: Logged, muscle: MuscleGroup): MuscleSets {
    const { primary, secondary } = this.targets(logged)
    if (primary.includes(muscle)) return { main: entrySetCount(logged.entry), secondary: 0 }
    if (secondary.includes(muscle)) return { main: 0, secondary: entrySetCount(logged.entry) }
    return { main: 0, secondary: 0 }
  }

  /** The sets for `muscle` from `start` on — everything without one. */
  sets(muscle: MuscleGroup, since: Date | undefined): MuscleSets {
    const total = { main: 0, secondary: 0 }
    for (const logged of this.entries) {
      if (since && logged.date < since) continue
      const counted = this.counted(logged, muscle)
      total.main += counted.main
      total.secondary += counted.secondary
    }
    return total
  }

  /** Every muscle the entry's exercise trains, main ones first. */
  muscles(logged: Logged): MuscleGroup[] {
    const { primary, secondary } = this.targets(logged)
    return [...primary, ...secondary]
  }

  /**
   * The workouts that trained `muscle`, newest first, each with its entries
   * for it in the workout's order and their sets. A note alone keeps a
   * workout in, as in an exercise's history.
   */
  workouts(muscle: MuscleGroup): { workout: WorkoutRecord; date: Date; entries: Logged[]; sets: MuscleSets }[] {
    const byWorkout = new Map<WorkoutRecord, Logged[]>()
    for (const logged of this.entries) {
      if (!this.muscles(logged).includes(muscle)) continue
      byWorkout.set(logged.workout, [...(byWorkout.get(logged.workout) ?? []), logged])
    }
    return [...byWorkout].map(([workout, entries]) => ({
      workout,
      date: entries[0]!.date,
      entries,
      sets: entries.reduce((sum, l) => add(sum, this.counted(l, muscle)), { main: 0, secondary: 0 }),
    })).sort((a, b) => b.date.getTime() - a.date.getTime())
  }

  /** The sets for `muscle` in each of the last `count` weeks, oldest first, the last the week of `now`; a week without any is a zero. */
  weeks(muscle: MuscleGroup, count: number, now: Date, zone: Zone): { start: Date; sets: MuscleSets }[] {
    const thisWeek = startOfWeek(now, zone)
    const starts = Array.from({ length: count }, (_, i) => addDays(thisWeek, -7 * (count - 1 - i), zone))
    const byWeek = new Map(starts.map((s) => [s.getTime(), { main: 0, secondary: 0 }]))
    for (const logged of this.entries) {
      const week = byWeek.get(startOfWeek(logged.date, zone).getTime())
      if (!week) continue
      const counted = this.counted(logged, muscle)
      week.main += counted.main
      week.secondary += counted.secondary
    }
    return starts.map((start) => ({ start, sets: byWeek.get(start.getTime())! }))
  }

  /** The last time a set was logged for `muscle`; a note alone is not a muscle trained. */
  lastTrained(muscle: MuscleGroup): Date | undefined {
    let last: Date | undefined
    for (const logged of this.entries) {
      if (!logged.entry.sets.some(counts) || !this.muscles(logged).includes(muscle)) continue
      if (!last || logged.date > last) last = logged.date
    }
    return last
  }

  get firstWorkout(): Date | undefined {
    let first: Date | undefined
    for (const { date } of this.entries) if (!first || date < first) first = date
    return first
  }

  /** The exercises that count for no muscle, each once, by the spelling of its newest entry. */
  get unfiledNames(): string[] {
    const names = new Map<string, { name: string; date: Date }>()
    for (const logged of this.entries) {
      const { primary, secondary } = this.targets(logged)
      if (primary.length + secondary.length > 0) continue
      const known = names.get(logged.identity)
      if (known && known.date >= logged.date) continue
      names.set(logged.identity, { name: logged.entry.exercise.trim(), date: logged.date })
    }
    return [...names.values()].map((n) => n.name).sort((a, b) => a.localeCompare(b))
  }
}

/** `MuscleHeat`: each muscle's sets in a period, and its share of the most trained one's. */
export interface Heat {
  start: Date | undefined
  sets: Map<MuscleGroup, MuscleSets>
  share(muscle: MuscleGroup): number
}

export function heat(history: MuscleHistory, period: Period, now: Date, zone: Zone): Heat {
  const start = periodStart(period, now, history.firstWorkout, zone)
  const sets = new Map(muscleGroups.map((muscle) => [muscle, history.sets(muscle, start)] as const))
  const highest = Math.max(0, ...[...sets.values()].map(weighted))
  return {
    start,
    sets,
    share: (muscle) => (highest > 0 ? weighted(sets.get(muscle)!) / highest : 0),
  }
}

// MARK: - Progress

export const metrics = ['estimatedMax', 'maxWeight', 'volume', 'mostReps'] as const
export type Metric = (typeof metrics)[number]

export const metricNames: Record<Metric, string> = {
  estimatedMax: 'Est. 1RM', maxWeight: 'Max Weight', volume: 'Volume', mostReps: 'Most Reps',
}

type Side = 'both' | 'left' | 'right'
const sideOrder: Record<Side, number> = { both: 0, left: 1, right: 2 }

export interface LoggedSet {
  side: Side
  weightKg: number
  reps: number
  assistanceKg?: number
  /** The set in the file, for a history that marks it. */
  source?: SetRecord
}

function loadKg(set: LoggedSet): number {
  return set.assistanceKg != null ? -set.assistanceKg : set.weightKg
}

interface Session {
  workoutID: string
  date: Date
  mode: string
  sets: LoggedSet[]
}

/** A personal record: the best set ever logged, and when. */
export interface PersonalRecord {
  date: Date
  mode: string
  set: LoggedSet
  /** `left` or `right` for a side's own record. */
  side: Side
}

export interface Point {
  date: Date
  line: Side
  mode: string
  value: number
  best: LoggedSet | undefined
  setCount: number
}

/** `ExerciseProgress.estimatedMax`, by Epley; a single rep is its own max. */
export function estimatedMax(weightKg: number, reps: number): number {
  return reps === 1 ? weightKg : weightKg * (1 + reps / 30)
}

/** `ExerciseProgress.line`: left and right in an L/R log, the shared list otherwise. */
function line(side: string, mode: string): Side | undefined {
  if (mode === 'perSide' && (side === 'left' || side === 'right')) return side
  if ((mode === 'bilateral' || mode === 'oneSided') && side === 'both') return 'both'
  return undefined
}

function isLift(set: LoggedSet): boolean {
  return set.reps > 0
}

/** Swift's `max(by:)`: the first of the greatest. */
function maxBy<T>(items: T[], less: (a: T, b: T) => boolean): T | undefined {
  let best: T | undefined
  for (const item of items) if (best === undefined || less(best, item)) best = item
  return best
}

function lessTuple(a: [number, number], b: [number, number]): boolean {
  return a[0] < b[0] || (a[0] === b[0] && a[1] < b[1])
}

/** `ExerciseProgress`: one exercise's history as points to draw. */
export class Progress {
  readonly sessions: Session[]

  constructor(entries: Logged[]) {
    this.sessions = entries.map(({ entry, workout, date }) => ({
      workoutID: workout.id,
      date,
      mode: entry.mode,
      sets: sortedSets(entry.sets)
        .filter((set) => isDone(set) && line(set.side, entry.mode) != null && logsWeightAndReps(set))
        .map((set) => ({
          side: set.side as Side,
          weightKg: weightKg(set) ?? 0,
          reps: reps(set) ?? 0,
          assistanceKg: assistanceKg(set),
          source: set,
        })),
    }))
  }

  get countsAssistance(): boolean {
    return this.sessions.some((s) => s.sets.some((set) => isLift(set) && set.assistanceKg != null))
  }

  /** The numbers worth offering, in the order the app's switcher shows them. */
  get metrics(): Metric[] {
    const lifts = this.sessions.flatMap((s) => s.sets).filter(isLift)
    if (lifts.length === 0) return []
    if (lifts.some((set) => set.weightKg > 0)) return [...metrics]
    return this.countsAssistance ? ['maxWeight', 'mostReps'] : ['mostReps']
  }

  /**
   * `ExerciseProgress.records`: the heaviest weight, at the same weight the
   * most reps, the earlier set winning a tie; bodyweight sets only until a
   * weighted one, assisted sets never. A shared weight and one side's each
   * have their own record, the one logged last first; once the sides were
   * logged apart, each side has its own.
   */
  get records(): PersonalRecord[] {
    const apart = this.sessions.some((s) => s.mode === 'perSide')
    const best = new Map<string, PersonalRecord>()
    const lastLogged = new Map<boolean, number>()
    for (const session of [...this.sessions].sort((a, b) => a.date.getTime() - b.date.getTime())) {
      const perSide = session.mode !== 'bilateral'
      for (const set of session.sets) {
        if (!isLift(set) || set.assistanceKg != null) continue
        const sides: Side[] = session.mode === 'bilateral' ? ['both'] : session.mode === 'oneSided' ? (apart ? ['left', 'right'] : ['both']) : set.side === 'both' ? [] : [set.side]
        for (const side of sides) {
          const key = `${perSide}|${side}`
          lastLogged.set(perSide, session.date.getTime())
          const record = best.get(key)
          if (record && !lessTuple([record.set.weightKg, record.set.reps], [set.weightKg, set.reps])) continue
          best.set(key, { date: session.date, mode: session.mode, set, side })
        }
      }
    }
    return [...best.entries()]
      .sort(([a, ra], [b, rb]) => {
        const first = lastLogged.get(a.startsWith('true'))!
        const second = lastLogged.get(b.startsWith('true'))!
        return first !== second ? second - first : sideOrder[ra.side] - sideOrder[rb.side]
      })
      .map(([, record]) => record)
  }

  /** Whether "Per Side" is worth offering: a two-sided entry next to a one-sided one. */
  get canCompareSides(): boolean {
    const modes = new Set(this.sessions.filter((s) => s.sets.length > 0).map((s) => s.mode))
    return modes.has('bilateral') && modes.size > 1
  }

  points(metric: Metric): Point[] {
    const groups = new Map<string, { date: Date; line: Side; mode: string; sets: LoggedSet[] }>()
    for (const session of this.sessions) {
      for (const set of session.sets) {
        if (!isLift(set)) continue
        const side = line(set.side, session.mode)
        if (!side) continue
        const key = `${session.workoutID}|${side}|${session.mode}`
        const group = groups.get(key) ?? { date: session.date, line: side, mode: session.mode, sets: [] }
        group.sets.push(set)
        groups.set(key, group)
      }
    }
    const counting = this.countsAssistance
    const points: Point[] = []
    for (const group of groups.values()) {
      const result = point(metric, group.sets, counting)
      if (result) points.push({ date: group.date, line: group.line, mode: group.mode, value: result[0], best: result[1], setCount: group.sets.length })
    }
    return points.sort((a, b) => a.date.getTime() - b.date.getTime() || sideOrder[a.line] - sideOrder[b.line])
  }
}

function point(metric: Metric, sets: LoggedSet[], countingAssistance: boolean): [number, LoggedSet | undefined] | undefined {
  const weightedSets = sets.filter((set) => set.weightKg > 0)
  switch (metric) {
    case 'estimatedMax': {
      const best = maxBy(weightedSets, (a, b) => estimatedMax(a.weightKg, a.reps) < estimatedMax(b.weightKg, b.reps))
      return best && [estimatedMax(best.weightKg, best.reps), best]
    }
    case 'maxWeight': {
      const loaded = countingAssistance ? sets : weightedSets
      const best = maxBy(loaded, (a, b) => lessTuple([loadKg(a), a.reps], [loadKg(b), b.reps]))
      return best && [loadKg(best), best]
    }
    case 'volume':
      if (weightedSets.length === 0) return undefined
      return [weightedSets.reduce((sum, set) => sum + set.weightKg * set.reps, 0), undefined]
    case 'mostReps': {
      const best = maxBy(sets, (a, b) => lessTuple([a.reps, loadKg(a)], [b.reps, loadKg(b)]))
      return best && [best.reps, best]
    }
  }
}

/**
 * `ExerciseEntry.sortedSets`: a file lists them in order already; a set's
 * number is its place among its side's.
 */
function sortedSets<T>(sets: T[]): T[] {
  return sets
}

/** `ExerciseHistory`: each exercise's entries that belong in a history, by identity. */
export function exerciseHistories(file: BackupFile): Map<string, Logged[]> {
  const histories = new Map<string, Logged[]>()
  for (const logged of loggedEntries(file)) {
    if (!belongsInHistory(logged.entry)) continue
    const list = histories.get(logged.identity) ?? []
    list.push(logged)
    histories.set(logged.identity, list)
  }
  for (const list of histories.values()) list.sort((a, b) => b.date.getTime() - a.date.getTime())
  return histories
}

// MARK: - In words

/** `ProgressMetric.text`: an estimate to the whole unit, a weight as weights are written, reps counted. */
export function metricText(metric: Metric, value: number, unit: Unit): string {
  const inUnit = unit === 'kg' ? value : value / 0.45359237
  switch (metric) {
    case 'estimatedMax': return `≈ ${formatNumber(Math.round(inUnit), 0)} ${unit}`
    case 'maxWeight': return formatWeight(value, unit)
    case 'volume': return `${formatNumber(Math.round(inUnit), 0)} ${unit}`
    case 'mostReps': return `${value} ${value === 1 ? 'rep' : 'reps'}`
  }
}

/** `Point.sourceText`: the set a value comes from, or how many sets for the volume; nothing for reps alone. */
export function sourceText(point: Point, unit: Unit): string | undefined {
  const set = point.best
  if (!set) return `${point.setCount} ${point.setCount === 1 ? 'set' : 'sets'}`
  if (set.assistanceKg != null) return `${formatWeight(set.assistanceKg, unit)} assist × ${set.reps}`
  if (set.weightKg <= 0) return undefined
  return `${formatWeight(set.weightKg, unit)} × ${set.reps}`
}

/** `Record.setText`: `65 kg × 10`, or `12 reps` without weight. */
export function recordText(record: PersonalRecord, unit: Unit): string {
  if (record.set.weightKg <= 0) return `${record.set.reps} ${record.set.reps === 1 ? 'rep' : 'reps'}`
  return `${formatWeight(record.set.weightKg, unit)} × ${record.set.reps}`
}

/** `ProgressMetric.explanation`: what the graph's number is. */
export function explanation(metric: Metric, countingAssistance: boolean): string {
  switch (metric) {
    case 'estimatedMax':
      return 'The best set of each workout, as an estimated one-rep max: weight × (1 + reps ÷ 30). Warm-up sets do not pull it down.' +
        (countingAssistance ? ' Assisted sets are left out.' : '')
    case 'maxWeight':
      return countingAssistance
        ? 'The heaviest load of each workout, lifted for at least one rep. Help counts below zero: 20 kg of assistance is −20, bodyweight is 0.'
        : 'The heaviest weight of each workout, lifted for at least one rep.'
    case 'volume':
      return 'Weight × reps, added up over every set of each workout. One-sided sets count one side, as logged.' +
        (countingAssistance ? ' Assisted sets add nothing.' : '')
    case 'mostReps':
      return 'The most reps in a single set of each workout.'
  }
}

/** `UnilateralMode.shortTitle`, for the capsule beside a workout. */
export const modeBadges: { [mode: string]: string } = { bilateral: 'Bilateral', oneSided: 'Unilateral', perSide: 'L/R' }
