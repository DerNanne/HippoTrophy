import { startOfDay, type Zone } from './calendar'
import { syncDate, type SyncTemplate } from './sync'

/**
 * Recently Deleted, as the app has it (`HippoTrophy/Models/Trash.swift`): a
 * deleted template can be restored for 90 days, then the iPhone deletes it
 * for good.
 */
export const trashDays = 90

/** How many days are left, counted in calendar days: all of them on the day itself. */
export function daysLeft(deletedAt: string, now = new Date(), zone: Zone = 'local'): number {
  // Rounded: a day the clocks change on is an hour longer or shorter.
  const gone = Math.round((startOfDay(now, zone).getTime() - startOfDay(new Date(deletedAt), zone).getTime()) / 86_400_000)
  return Math.min(trashDays, Math.max(0, trashDays - gone))
}

export function deleted(template: SyncTemplate, now = new Date()): SyncTemplate {
  return { ...template, deletedAt: syncDate(now) }
}

/**
 * Back on the shelf. A planned workout whose day is over comes back as today's,
 * or it would be gone again at once; one whose day is still to come keeps it.
 */
export function restored(template: SyncTemplate, now = new Date(), zone: Zone = 'local'): SyncTemplate {
  const { deletedAt: _, ...rest } = template
  const today = startOfDay(now, zone)
  return rest.plannedFor && new Date(rest.plannedFor) < today ? { ...rest, plannedFor: syncDate(today) } : rest
}
