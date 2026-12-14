/**
 * Days, weeks and months the way the app counts them, in one time zone:
 * `utc` for the tests (the app's export is counted in UTC), `local` for the
 * page. Weeks start on Monday.
 */
export type Zone = 'utc' | 'local'

interface Parts {
  year: number
  month: number // 0-based
  day: number
}

function parts(date: Date, zone: Zone): Parts {
  return zone === 'utc'
    ? { year: date.getUTCFullYear(), month: date.getUTCMonth(), day: date.getUTCDate() }
    : { year: date.getFullYear(), month: date.getMonth(), day: date.getDate() }
}

function make({ year, month, day }: Parts, zone: Zone): Date {
  return zone === 'utc' ? new Date(Date.UTC(year, month, day)) : new Date(year, month, day)
}

export function startOfDay(date: Date, zone: Zone): Date {
  return make(parts(date, zone), zone)
}

/** `2026-11-13` */
export function dayKey(date: Date, zone: Zone): string {
  const { year, month, day } = parts(date, zone)
  return `${String(year).padStart(4, '0')}-${String(month + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`
}

export function addDays(date: Date, days: number, zone: Zone): Date {
  const p = parts(date, zone)
  return make({ ...p, day: p.day + days }, zone)
}

/**
 * Months from a day's start, the day kept where the month has it and the
 * month's last day where it does not — 31 March less one month is 28
 * February, as Foundation's calendar has it.
 */
export function addMonths(date: Date, months: number, zone: Zone): Date {
  const p = parts(date, zone)
  const target = p.year * 12 + p.month + months
  const year = Math.floor(target / 12)
  const month = target - year * 12
  const lastDay = parts(make({ year, month: month + 1, day: 0 }, zone), zone).day
  return make({ year, month, day: Math.min(p.day, lastDay) }, zone)
}

/** The Monday a day's week starts on. */
export function startOfWeek(date: Date, zone: Zone): Date {
  const day = startOfDay(date, zone)
  const weekday = zone === 'utc' ? day.getUTCDay() : day.getDay()
  return addDays(day, -((weekday + 6) % 7), zone)
}
