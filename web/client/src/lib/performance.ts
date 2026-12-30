import type { EntryRecord, SetRecord, ValueRecord } from './backup'
import { startOfDay, type Zone } from './calendar'
import { resultText } from './intervals'
import { duration, number, weight, type Unit } from './format'
import { assistanceKg, counts, isDone, logsWeightAndReps, reps, weightKg } from './training'

/**
 * What an entry did, in one line, as the app's `LastPerformance` writes it
 * (`HippoTrophy/Models/LastPerformance.swift`): `3×8 @ 60 kg`, sets of the
 * same reps and load folded together, per side where the sides were logged
 * apart; for anything else the values of the last done set.
 */
interface LoggedSet {
  side: string
  reps: number
  weightKg: number
  assistanceKg?: number
}

/** `undefined` when the entry holds nothing worth a line. */
export function performance(entry: EntryRecord, unit: Unit): string | undefined {
  // The last set of intervals is the cool-down, which says nothing.
  const intervals = resultText(entry)
  if (intervals !== undefined) return intervals
  const done = entry.sets.filter(isDone)
  const logged = done
    .filter(logsWeightAndReps)
    .map((set): LoggedSet | undefined => {
      const r = reps(set) ?? 0
      const w = weightKg(set) ?? 0
      const a = assistanceKg(set)
      if (r <= 0 && w <= 0 && a == null) return undefined
      return { side: set.side, reps: r, weightKg: w, ...(a != null ? { assistanceKg: a } : {}) }
    })
    .filter((s): s is LoggedSet => s != null)
  const fields = logged.length ? [] : fieldsOf(done.at(-1), unit)
  if (!logged.length && !fields.length) return undefined
  const fieldText = fields.join(' · ')
  if (!logged.length) return fieldText
  const setText = setBody(logged, entry.mode, unit)
  return fields.length ? `${setText} · ${fieldText}` : setText
}

function fieldsOf(set: SetRecord | undefined, unit: Unit): string[] {
  return (set?.values ?? []).filter((v) => v.number != null || (v.text?.trim() ?? '') !== '').map((v) => `${v.label} ${display(v, unit)}`)
}

/** `FieldValue.displayText`: a value as the app writes it beside its title. */
function display(v: ValueRecord, unit: Unit): string {
  if (v.number == null) return v.text?.trim() ?? ''
  switch (v.type) {
    case 'weight': case 'assistance': return weight(v.number, unit)
    case 'time': return duration(v.number)
    case 'reps': return number(v.number, 0)
    default: return number(v.number)
  }
}

function setBody(sets: LoggedSet[], mode: string, unit: Unit): string {
  if (mode === 'oneSided') return `${setList(sets, unit)} per side`
  if (mode === 'perSide') {
    const parts = (['left', 'right'] as const)
      .map((side) => {
        const own = sets.filter((s) => s.side === side)
        return own.length ? `${side === 'left' ? 'L' : 'R'} ${setList(own, unit)}` : undefined
      })
      .filter((p): p is string => p != null)
    return parts.length ? parts.join(' — ') : setList(sets, unit)
  }
  return setList(sets, unit)
}

function load(set: LoggedSet, unit: Unit): string {
  return set.assistanceKg != null ? `assist ${weight(set.assistanceKg, unit)}` : weight(set.weightKg, unit)
}

function setList(sets: LoggedSet[], unit: Unit): string {
  const terms: string[] = []
  for (let i = 0; i < sets.length; ) {
    const set = sets[i]!
    let n = 1
    while (i + n < sets.length && sets[i + n]!.reps === set.reps && load(sets[i + n]!, unit) === load(set, unit)) n++
    // A weight of zero is left off — bodyweight sets are logged that way; help is printed whatever it is.
    const base = `${n}×${set.reps}`
    terms.push(set.assistanceKg != null ? `${base} @ ${weight(set.assistanceKg, unit)} assist` : set.weightKg > 0 ? `${base} @ ${weight(set.weightKg, unit)}` : base)
    i += n
  }
  return terms.join(' · ')
}

/** `LastPerformance.age(of:now:)`: today, yesterday, days or weeks ago, past two months the date. */
export function age(date: Date, now: Date, zone: Zone = 'local'): string {
  const days = Math.round((startOfDay(now, zone).getTime() - startOfDay(date, zone).getTime()) / 86_400_000)
  if (days < 0 || days > 62) {
    const sameYear = date.getFullYear() === now.getFullYear()
    return date.toLocaleDateString(undefined, sameYear ? { day: 'numeric', month: 'short' } : { day: 'numeric', month: 'short', year: 'numeric' })
  }
  if (days === 0) return 'today'
  if (days === 1) return 'yesterday'
  if (days < 14) return `${days} days ago`
  const weeks = Math.floor(days / 7)
  return `${weeks} weeks ago`
}

/** Whether the entry has any set worth counting — `ExerciseEntry.hasLoggedData`. */
export function hasLoggedData(entry: EntryRecord): boolean {
  return entry.sets.some(counts)
}
