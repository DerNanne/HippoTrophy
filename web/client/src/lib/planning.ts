import { dayKey, startOfDay, type Zone } from './calendar'
import type { SyncDocument } from './document'
import { newId, newPartId } from './editing'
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

/** A copy of a template for today, to change and to give another day: its exercises and sets are others too. */
export function plannedCopy(template: SyncTemplate, now = new Date(), zone: Zone = 'local'): SyncTemplate {
  const exercises = structuredClone(template.exercises).map((entry) => ({
    ...entry,
    id: newPartId(),
    sets: entry.sets.map((set) => ({ ...set, id: newPartId() })),
  }))
  return { ...template, id: newId(), plannedFor: syncDate(startOfDay(now, zone)), exercises }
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

/** How many days one not trained stays on the shelf, its own day included. */
const daysOnShelf = 7

/** The day so many days after another one, both as `2026-12-16`. */
function daysAfter(day: string, days: number): string {
  const date = new Date(`${day}T00:00:00Z`)
  date.setUTCDate(date.getUTCDate() + days)
  return date.toISOString().slice(0, 10)
}

/**
 * A document with the shelf tidied up, as the app does it when it looks at
 * the shelf: a planned workout nobody trained goes to Recently Deleted once
 * its week is over, as of noon UTC that day — a fixed moment, so that every
 * device writes the same (`PlannedWorkouts.expiry`). Nobody changed it, so
 * its stamp stays. What lay in Recently Deleted for long enough, the iPhone
 * deletes.
 */
export function tidied(document: SyncDocument, now = new Date(), zone: Zone = 'local'): SyncDocument {
  const today = dayKey(now, zone)
  const over = Object.entries(document.templates).flatMap(([id, template]) => {
    if (template.plannedFor === undefined || template.deletedAt !== undefined) return []
    const end = daysAfter(template.plannedFor, daysOnShelf)
    return end <= today ? [[id, { ...template, deletedAt: `${end}T12:00:00Z` }] as const] : []
  })
  if (over.length === 0) return document
  const templates = { ...document.templates, ...Object.fromEntries(over) }
  return { ...document, templates, templateOrder: document.templateOrder.filter((id) => templates[id]?.deletedAt === undefined) }
}
