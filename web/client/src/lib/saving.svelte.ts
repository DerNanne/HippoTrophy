import { flushSync } from 'svelte'
import { problemLine } from './problem'
import type { SyncOperation } from './sync'

/** What a page that edits calls with one save; false when it did not get through. */
export type Save = (operations: SyncOperation[]) => Promise<boolean>

/** What becomes of a save, for beside the button. */
export const afterSaving = 'Your other devices have it the next time they sync.'

/**
 * Saving from a page that edits, and the guard
 * for what is typed and not saved — one editor is open at a time, so one flag.
 */
export const saving = $state({ busy: false, problem: undefined as string | undefined, dirty: false })

/** Says what goes wrong with a save, and that one is on its way. False too when somebody called it off. */
export async function save(work: () => Promise<boolean>): Promise<boolean> {
  saving.busy = true
  saving.problem = undefined
  try {
    return await work()
  } catch (error) {
    saving.problem = problemLine(error)
    return false
  } finally {
    saving.busy = false
  }
}

/**
 * Whether something is typed and not saved. A field with a number in it says
 * what that is only once it is left, so the one being typed into is left first.
 */
function unsaved(): boolean {
  const field = document.activeElement
  if (field instanceof HTMLInputElement) field.blur()
  flushSync()
  return saving.dirty
}

/** Asks before what is typed is lost; true when the page may go on. */
export function mayLeave(): boolean {
  return !unsaved() || confirm('Leave without saving your changes?')
}

/**
 * For a link that does more than lead to an address: asks at once, and stops
 * it if the answer is no. For every other link the router asks.
 */
export function leave(event: MouseEvent) {
  if (!mayLeave()) event.preventDefault()
}

addEventListener('beforeunload', (event) => {
  if (unsaved()) event.preventDefault()
})
