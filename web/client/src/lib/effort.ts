/**
 * Effort as the app rates a set (`EffortScale`): three levels, or reps in
 * reserve in halves from 0 to 10. A stored value the scale cannot hold has no
 * label: nothing is guessed from it.
 */
export const levelLabels = ['Easy', 'Normal', 'Hard']

export const scaleNames: Record<string, string> = {
  off: 'Off',
  levels: 'Easy, Normal, Hard',
  rir: 'Reps in Reserve (RIR)',
}

/** What a tap offers, as stored value and label; one per band for RIR, hardest first. */
export function choices(scale: string): { value: number; label: string }[] {
  if (scale === 'levels') return levelLabels.map((label, value) => ({ value, label }))
  if (scale === 'rir') return [0, 0.5, 1, 2, 3, 4].map((value) => ({ value, label: `RIR ${value}${value === 4 ? '+' : ''}` }))
  return []
}

export function effortLabel(scale: string, stored: number | undefined): string | undefined {
  if (stored == null) return undefined
  if (scale === 'levels') return Number.isInteger(stored) ? levelLabels[stored] : undefined
  if (scale === 'rir') return stored >= 0 && stored <= 10 && stored * 2 === Math.round(stored * 2) ? `RIR ${stored}` : undefined
  return undefined
}

/**
 * The bands reps in reserve are drawn in, as the app's `RIRBand`: from the
 * preset up to the next band's. Coarse where estimating is coarse, fine near
 * failure.
 */
export const rirBands = [
  { name: 'failure', preset: 0, label: '0', meaning: 'Failure — nothing left' },
  { name: 'half', preset: 0.5, label: '0.5', meaning: 'Half a rep left, at most' },
  { name: 'one', preset: 1, label: '1', meaning: 'One more rep' },
  { name: 'two', preset: 2, label: '2', meaning: 'Two more reps' },
  { name: 'three', preset: 3, label: '3', meaning: 'Three more reps' },
  { name: 'four', preset: 4, label: '4+', meaning: 'Four or more — easy' },
] as const

export function rirBand(rir: number) {
  return [...rirBands].reverse().find((b) => rir >= b.preset) ?? rirBands[0]
}

export const rirRange = { min: 0, max: 10, step: 0.5 }

/** A value of reps in reserve as the app shows it: no trailing zero. */
export function formatRir(rir: number): string {
  return String(Math.round(rir * 10) / 10)
}

/** What a stored value means on a scale, or nothing — never a guess. */
export function readEffort(scale: string, stored: number | undefined): { level: number } | { rir: number } | undefined {
  if (effortLabel(scale, stored) == null || stored == null) return undefined
  return scale === 'levels' ? { level: stored } : { rir: stored }
}
