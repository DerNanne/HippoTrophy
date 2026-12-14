import { send } from './dav'
import type { SyncOperation } from './sync'

/**
 * Saving from a page that edits: one save is one file in the inbox, then
 * the inbox is read again so the page shows it waiting. And the guard for
 * what is typed and not saved — one editor is open at a time, so one flag.
 */
export const saving = $state({ busy: false, problem: undefined as string | undefined, dirty: false })

export async function save(user: string, operations: SyncOperation[], refreshInbox: () => Promise<void>): Promise<boolean> {
  saving.busy = true
  saving.problem = undefined
  try {
    await send(user, operations)
    await refreshInbox()
    return true
  } catch (error) {
    saving.problem = error instanceof Error ? error.message : String(error)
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
