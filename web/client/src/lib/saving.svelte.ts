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

/** For a link away from the editor: asks before what is typed is lost, and stops the link if the answer is no. */
export function leave(event: MouseEvent) {
  if (saving.dirty && !confirm('Leave without saving your changes?')) event.preventDefault()
}

addEventListener('beforeunload', (event) => {
  if (saving.dirty) event.preventDefault()
})
