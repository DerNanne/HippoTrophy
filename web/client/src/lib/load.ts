import type { BackupFile } from './backup'
import { backupView, photoHash } from './backupView'
import { lastChange, type SyncDocument } from './document'
import type { Server } from './server'

/** What the pages show. */
export interface Loaded {
  user: string
  /** The document as the backup it would be: what the app counts from, the page counts from too. */
  file: BackupFile
  revision: string
  /** When somebody last changed something, on whichever device. */
  changedAt?: string
  /** Where the server has a photo, by the name `file` has for it. */
  photoAddress: (name: string) => string
}

export function fromDocument(document: SyncDocument, revision: string, user: string, server: Server): Loaded {
  return {
    user, revision, file: backupView(document), changedAt: lastChange(document), photoAddress: (name) => server.photoAddress(photoHash(name)),
  }
}
