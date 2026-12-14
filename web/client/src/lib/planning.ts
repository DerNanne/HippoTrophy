import { startOfDay, type Zone } from './calendar'
import { newId } from './editing'
import { syncDate, type SyncTemplate } from './sync'

/**
 * Planned workouts, as the app has them
 * (`HippoTrophy/Templates/PlannedWorkouts.swift`): templates for one day, gone
 * once they are trained. They stand first, by that day.
 */

/** The planned ones of templates in their order, the earliest first; two on one day keep their order. */
export function plannedByDay<T extends { plannedFor?: string }>(templates: T[]): T[] {
  return templates
    .filter((t) => t.plannedFor)
    .sort((a, b) => new Date(a.plannedFor!).getTime() - new Date(b.plannedFor!).getTime())
}

/** A copy of a template for today, to change and to give another day. */
export function plannedCopy(template: SyncTemplate, now = new Date(), zone: Zone = 'local'): SyncTemplate {
  return { ...structuredClone(template), id: newId(), plannedFor: syncDate(startOfDay(now, zone)) }
}

/** The template on another day, or on any day when there is none. */
export function onDay<T extends { plannedFor?: string }>(template: T, plannedFor: string | undefined): T {
  const { plannedFor: _, ...rest } = template
  return (plannedFor ? { ...rest, plannedFor } : rest) as T
}

/** What a list says of the day: Today, Tomorrow, Yesterday, a weekday within the coming week, or else the date. */
export function dayLabel(day: string, now = new Date(), zone: Zone = 'local', locale?: string): string {
  const date = new Date(day)
  const days = Math.round((startOfDay(date, zone).getTime() - startOfDay(now, zone).getTime()) / 86_400_000)
  if (days === 0) return 'Today'
  if (days === 1) return 'Tomorrow'
  if (days === -1) return 'Yesterday'
  const timeZone = zone === 'utc' ? 'UTC' : undefined
  if (days > 1 && days < 7) return date.toLocaleDateString(locale, { weekday: 'short', timeZone })
  const sameYear = startOfDay(date, zone).getFullYear() === startOfDay(now, zone).getFullYear()
  return date.toLocaleDateString(locale, { month: 'short', day: 'numeric', year: sameYear ? undefined : 'numeric', timeZone })
}
