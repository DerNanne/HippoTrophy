import type { EnergyRecord, HealthImportRecord, HeartRateRecord, WorkoutRecord } from './backup'

/**
 * What was measured in a workout and where it came from, worded and drawn as
 * the app does. To look at only: nobody edits a measurement, here or there.
 */

/** `BurnedEnergy.text`: `320 kcal active · 410 total`. */
export function energyText(energy: EnergyRecord): string {
  const active = `${energy.active.toLocaleString()} kcal active`
  return energy.resting == null ? active : `${active} · ${(energy.active + energy.resting).toLocaleString()} total`
}

/** `HealthImport.text`: `Imported from Apple Health · Ride Log`. */
export function healthImportText(origin: HealthImportRecord): string {
  const said = origin.createdWorkout ? 'Imported from Apple Health' : 'Includes data from Apple Health'
  return [said, ...new Set(origin.entries.map((entry) => entry.source))].join(' · ')
}

/** Apple's numbers for traditional and functional strength training. */
const strengthActivities = new Set([50, 20])

/**
 * `WorkoutSession.isBareStrengthTraining`: strength training from Apple
 * Health with nothing logged — it was trained, and nobody knows what.
 */
export function isBareStrengthTraining(workout: WorkoutRecord): boolean {
  return workout.exercises.length === 0 && workout.healthImport?.createdWorkout === true
    && workout.healthImport.entries.some((entry) => strengthActivities.has(entry.activity))
}

// MARK: - The curve, `HeartRateCourse`

export interface CoursePoint {
  /** Minutes since the measurement began, long breaks left out. */
  minute: number
  bpm: number
}

/** A gap longer than this was no part of the training, and is drawn as `shownBreak`. In seconds. */
const longestGap = 10 * 60
const shownBreak = 60

/** The points of the curve, one line for each stretch measured. */
export function courseLines(heartRate: HeartRateRecord): CoursePoint[][] {
  let elapsed = 0
  let lastEnd: number | undefined
  return heartRate.parts.map((part) => {
    const start = new Date(part.startedAt).getTime() / 1000
    if (lastEnd != null) {
      const gap = Math.max(0, start - lastEnd)
      elapsed += gap > longestGap ? shownBreak : gap
    }
    const line = part.values.map((bpm, i) => ({ minute: (elapsed + i * part.secondsPerValue) / 60, bpm }))
    const length = part.values.length * part.secondsPerValue
    elapsed += length
    lastEnd = start + length
    return line
  })
}

/** The range the curve is drawn in: around what was measured, in tens. */
export function courseRange(heartRate: HeartRateRecord): { low: number; high: number } {
  const values = heartRate.parts.flatMap((part) => part.values)
  const low = Math.floor((values.length ? Math.min(...values) : 60) / 10) * 10
  const high = Math.ceil(Math.max(values.length ? Math.max(...values) : 100, heartRate.maximum) / 10) * 10
  return { low: Math.max(0, low - 10), high: Math.max(high, low + 20) }
}

/** The minutes named below the curve: whole ones, five at most. */
export function courseMarks(minutes: number): number[] {
  const last = Math.trunc(minutes)
  const step = [1, 2, 5, 10, 15, 20, 30, 60].find((s) => Math.trunc(last / s) < 5) ?? Math.trunc(last / 4) + 1
  return Array.from({ length: Math.trunc(last / step) + 1 }, (_, i) => i * step)
}
