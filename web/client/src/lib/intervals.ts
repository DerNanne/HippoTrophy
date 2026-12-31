import type { EntryRecord, ExerciseRecord, SetRecord } from './backup'
import { newPartId } from './editing'
import { duration } from './format'
import type { SyncEntry, SyncSet, SyncValue } from './sync'
import { exerciseKey, isDone } from './training'

/**
 * Interval training, as the app has it (`SharedWithWatch/IntervalPhase.swift`
 * and `IntervalPlan.swift`): a phase is a set with a round, an intensity and a
 * duration, and the plan is read back from them. The timer that leads through
 * it is the iPhone's and the watch's; here it is planned and read.
 */

type Role = 'round' | 'intensity' | 'duration' | 'setting' | 'target' | 'result'

/** What an interval can be; warming up and cooling down stand outside the rounds. */
export const intensities = ['Easy', 'Medium', 'Hard', 'All Out']

/** What each field is (`IntervalField.roles`); `undefined` for an exercise without intervals. */
export function roles(fields: { label: string; type: string }[]): Role[] | undefined {
  const find = (type: string, title?: string) => fields.findIndex((f) => f.type === type && (title === undefined || exerciseKey(f.label) === title))
  const round = find('number', 'round')
  const intensity = find('text', 'intensity')
  const time = find('time')
  if (round < 0 || intensity < 0 || time < 0) return undefined
  const target = find('number', 'target hr')
  const setting = fields.findIndex((f, i) => i !== round && i !== target && f.type === 'number' && !exerciseKey(f.label).startsWith('distance'))
  return fields.map((_, i) => (i === round ? 'round' : i === intensity ? 'intensity' : i === time ? 'duration' : i === setting ? 'setting' : i === target ? 'target' : 'result'))
}

export function trainsIntervals(entry: EntryRecord): boolean {
  return entry.sets[0] !== undefined && roles(entry.sets[0].values) !== undefined
}

/** The level or the incline of an entry, by its title; `undefined` where nothing is set. */
export function settingLabel(entry: EntryRecord): string | undefined {
  const values = entry.sets[0]?.values ?? []
  const at = roles(values)?.indexOf('setting') ?? -1
  return at < 0 ? undefined : values[at]!.label
}

/** Whether an entry has a place for the heart rate to train at. */
export function takesTarget(entry: EntryRecord): boolean {
  return roles(entry.sets[0]?.values ?? [])?.includes('target') ?? false
}

export interface Step {
  intensity: string
  /** 0 for one that goes on until it is skipped. */
  seconds: number
  setting?: number
  /** The heart rate to train at, in beats per minute. */
  target?: number
}

export interface Phase extends Step {
  round?: number
}

export interface IntervalPlan {
  warmUp?: Step
  block: Step[]
  rounds: number
  coolDown?: Step
}

export const maxRounds = 50
export const maxSteps = 10
export const standardPlan: IntervalPlan = { block: [{ intensity: 'Hard', seconds: 30 }, { intensity: 'Easy', seconds: 90 }], rounds: 6 }
export const standardWarmUp: Step = { intensity: 'Warm-Up', seconds: 300 }
export const standardCoolDown: Step = { intensity: 'Cool-Down', seconds: 300 }

export function phaseOf(set: SetRecord): Phase | undefined {
  const found = roles(set.values)
  if (!found) return undefined
  const value = (role: Role) => set.values[found.indexOf(role)]
  const round = value('round')?.number
  const setting = value('setting')?.number
  const target = Math.trunc(value('target')?.number ?? 0)
  return {
    intensity: value('intensity')?.text?.trim() ?? '',
    seconds: Math.max(0, Math.trunc(value('duration')?.number ?? 0)),
    ...(round != null ? { round: Math.trunc(round) } : {}),
    ...(setting != null ? { setting } : {}),
    ...(target > 0 ? { target } : {}),
  }
}

export function phasesOf(entry: EntryRecord): Phase[] {
  return entry.sets.map(phaseOf).filter((p): p is Phase => p !== undefined)
}

function step({ round: _, ...rest }: Phase): Step {
  return rest
}

/** The plan behind phases (`IntervalPlan.init`); `undefined` without a round. */
export function planOf(phases: Phase[]): IntervalPlan | undefined {
  const first = phases.findIndex((p) => p.round !== undefined)
  if (first < 0) return undefined
  const last = phases.reduce((at, p, i) => (p.round !== undefined ? i : at), first)
  const warmUp = first > 0 ? step(phases[0]!) : undefined
  const coolDown = last < phases.length - 1 ? step(phases.at(-1)!) : undefined
  return {
    ...(warmUp ? { warmUp } : {}),
    block: phases.slice(first, last + 1).filter((p) => p.round === phases[first]!.round).map(step),
    rounds: new Set(phases.flatMap((p) => p.round ?? [])).size,
    ...(coolDown ? { coolDown } : {}),
  }
}

export function planPhases({ warmUp, block, rounds, coolDown }: IntervalPlan): Phase[] {
  return [
    ...(warmUp ? [warmUp] : []),
    ...Array.from({ length: rounds }, (_, i) => block.map((s) => ({ ...s, round: i + 1 }))).flat(),
    ...(coolDown ? [coolDown] : []),
  ]
}

export function totalSeconds(plan: IntervalPlan): number {
  return planPhases(plan).reduce((sum, p) => sum + p.seconds, 0)
}

/** `Hard 0:30`. */
export function stepText({ intensity, seconds }: Step): string {
  const name = intensity || 'Interval'
  return seconds > 0 ? `${name} ${duration(seconds)}` : name
}

/**
 * The entry with its sets laid out as the plan says: a set that stays keeps its
 * id and what else is in it (`ExerciseEntry.plan`).
 */
export function planned(entry: SyncEntry, exercise: ExerciseRecord | undefined, plan: IntervalPlan, done = false): SyncEntry {
  const fields = exercise?.fields ?? entry.sets[0]?.values ?? []
  const sets = planPhases(plan).map((phase, i): SyncSet => {
    const set = entry.sets[i] ?? { id: newPartId(), side: 'both', done, values: fields.map(({ key, label, type }) => ({ key, label, type })) }
    const found = roles(set.values)
    if (!found) return set
    const values = set.values.map((value: SyncValue, v) => {
      const { number, text, typed, ...rest } = value
      switch (found[v]) {
        case 'round': return phase.round !== undefined ? { ...rest, number: phase.round } : rest
        case 'intensity': return phase.intensity ? { ...rest, text: phase.intensity } : rest
        case 'duration': return phase.seconds > 0 ? { ...rest, number: phase.seconds } : rest
        case 'setting': return phase.setting !== undefined ? { ...rest, number: phase.setting } : rest
        case 'target': return phase.target !== undefined ? { ...rest, number: phase.target } : rest
        default: return value
      }
    })
    return { ...set, values }
  })
  return { ...entry, sets }
}

/** What was trained of it, in one line (`IntervalResult`); `undefined` where nothing was. */
export function resultText(entry: EntryRecord): string | undefined {
  if (!trainsIntervals(entry) || !entry.sets.some(isDone)) return undefined
  const phases = phasesOf(entry)
  const rounds = [...new Set(phases.flatMap((p) => p.round ?? []))].sort((a, b) => a - b)
  const open = new Set(phases.filter((_, i) => !isDone(entry.sets[i]!)).map((p) => p.round))
  const whole = rounds.filter((round) => !open.has(round)).length
  const seconds = phases.reduce((sum, p, i) => sum + (isDone(entry.sets[i]!) ? p.seconds : 0), 0)
  const blocks = rounds.map((round) => phases.filter((p) => p.round === round).map(stepText).join(', '))
  const times = (block: string) => blocks.filter((b) => b === block).length
  const block = blocks.reduce<string | undefined>((best, b) => (best === undefined || times(b) > times(best) ? b : best), undefined)
  const all = `${rounds.length} ${rounds.length === 1 ? 'round' : 'rounds'}`
  const total = `Total ${duration(seconds)}`
  return block === undefined ? total : `${whole === rounds.length ? all : `${whole} of ${all}`} of ${block} · ${total}`
}
