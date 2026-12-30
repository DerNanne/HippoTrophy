import type { Unit } from './format'

/** What the viewer picked, kept in this browser only. */
function stored<T extends string>(key: string, fallback: T, allowed: readonly T[]): T {
  try {
    const value = localStorage.getItem(key) as T | null
    return value && allowed.includes(value) ? value : fallback
  } catch {
    return fallback
  }
}

export const settings = $state({
  unit: stored<Unit>('hippotrophy.unit', 'kg', ['kg', 'lb']),
  figure: stored<'male' | 'female'>('hippotrophy.figure', 'male', ['male', 'female']),
  /** In the cards of a template or workout being edited; the exercise list has them always. */
  pictures: stored<'show' | 'hide'>('hippotrophy.pictures', 'show', ['show', 'hide']),
  calories: stored<'show' | 'hide'>('hippotrophy.calories', 'show', ['show', 'hide']),
})

export function save(key: keyof typeof settings) {
  try {
    localStorage.setItem(`hippotrophy.${key}`, settings[key])
  } catch {
    // Private windows may refuse; the choice then lasts for this visit.
  }
}
