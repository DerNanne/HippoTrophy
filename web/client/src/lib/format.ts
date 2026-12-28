import type { SetRecord, ValueRecord } from './backup'

export type Unit = 'kg' | 'lb'
const poundsPerKg = 1 / 0.45359237

export function weight(kg: number, unit: Unit): string {
  const value = unit === 'kg' ? kg : kg * poundsPerKg
  return `${number(value, unit === 'kg' ? 2 : 1)} ${unit}`
}

export function number(value: number, digits = 2): string {
  return value.toLocaleString(undefined, { maximumFractionDigits: digits })
}

/** `m:ss`, or `h:mm:ss` from an hour on. */
export function duration(seconds: number): string {
  const s = Math.round(seconds)
  const h = Math.floor(s / 3600)
  const m = Math.floor((s % 3600) / 60)
  const rest = String(s % 60).padStart(2, '0')
  return h > 0 ? `${h}:${String(m).padStart(2, '0')}:${rest}` : `${m}:${rest}`
}

export function date(value: Date | string, style: 'long' | 'short' = 'long'): string {
  const d = typeof value === 'string' ? new Date(value) : value
  return style === 'long'
    ? d.toLocaleDateString(undefined, { weekday: 'short', year: 'numeric', month: 'short', day: 'numeric' })
    : d.toLocaleDateString(undefined, { month: 'short', day: 'numeric' })
}

export function time(value: Date | string): string {
  return (typeof value === 'string' ? new Date(value) : value).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' })
}

/** One value of a set as the app's set row shows it; empty for nothing logged. */
export function value(v: ValueRecord, unit: Unit): string {
  if (v.number == null) return v.text?.trim() ?? ''
  switch (v.type) {
    case 'weight': return weight(v.number, unit)
    case 'assistance': return `−${weight(v.number, unit)}`
    case 'reps': return `× ${number(v.number, 0)}`
    case 'time': return duration(v.number)
    default: return number(v.number)
  }
}

export function sideLabel(set: SetRecord): string {
  return set.side === 'left' ? 'L' : set.side === 'right' ? 'R' : ''
}

/** `1 set`, `3 sets`. */
export function count(n: number, one: string, many = `${one}s`): string {
  return `${n} ${n === 1 ? one : many}`
}

/** A file size as the app's file style says it: `840 KB`, `1.3 MB`. */
export function bytes(n: number): string {
  if (n < 1000) return `${n} bytes`
  const [value, unit] = n < 1e6 ? [n / 1e3, 'KB'] : [n / 1e6, 'MB']
  return `${value.toLocaleString(undefined, { maximumFractionDigits: value < 10 ? 1 : 0 })} ${unit}`
}

/** Things run together the way a sentence lists them: `A`, `A and B`, `A, B and C`. */
export function list(items: string[]): string {
  return items.length > 2 ? `${items.slice(0, -1).join(', ')} and ${items.at(-1)}` : items.join(' and ')
}
