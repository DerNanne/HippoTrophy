import { BackupError } from './backup'
import { DocumentError } from './document'

/** What keeps the page from showing what it should, and what helps. */
export interface Problem {
  message: string
  hint?: string
}

export class LoadError extends Error implements Problem {
  constructor(
    message: string,
    readonly hint?: string,
  ) {
    super(message)
  }
}

/** What went wrong with a save, in one line above the editor. */
export function problemLine(error: unknown): string {
  if (error instanceof LoadError && error.hint) return `${error.message} ${error.hint}`
  return error instanceof Error ? error.message : String(error)
}

export function problemOf(error: unknown): Problem {
  if (error instanceof LoadError) return { message: error.message, hint: error.hint }
  if (error instanceof BackupError) return { message: error.message }
  if (error instanceof DocumentError) {
    return error.kind === 'inconsistent'
      ? { message: 'What is on the server does not add up.', hint: error.message }
      : { message: error.message }
  }
  return { message: 'The data could not be read.', hint: String(error) }
}
