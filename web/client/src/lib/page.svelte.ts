import { edited, type Making } from './applying'
import type { BackupFile } from './backup'
import { backupOf, photoHash } from './backupView'
import { broughtIn, type Brought, type Unpacked } from './bringing'
import type { Choice, Clash } from './clashes'
import type { SyncDocument } from './document'
import type { ImportChoice } from './importing'
import { fromDocument, loadBackup, type Loaded } from './load'
import { tidied } from './planning'
import { problemOf, type Problem } from './problem'
import type { Day, Server } from './server'
import type { SyncOperation } from './sync'
import { write, type Held, type Writing } from './writing'

/** What an answer leaves the page with. */
interface Shown {
  data?: Loaded
  held?: Held
  problem?: Problem
  user?: string
  asksToSignIn?: boolean
}

/** Records somebody has to decide about before a save goes on. */
export interface Question {
  clashes: Clash[]
  /** With nothing, the save is called off. */
  answer: (choice?: Choice) => void
}

const signedOut: Shown = { asksToSignIn: true }

/**
 * What the page is about before any of its tabs: which server it is on, who
 * is signed in, what there is to show and what is wrong. What was loaded
 * stays when loading it anew fails, with the problem above it; it goes when
 * nobody is signed in any more — but not from under somebody who is saving.
 */
export class Page {
  data = $state.raw<Loaded | undefined>()
  problem = $state<Problem | undefined>()
  loading = $state(false)
  /** Signed in at the sync server. Apache asks for the login itself, before there is a page. */
  user = $state<string | undefined>()
  asksToSignIn = $state(false)
  /** The session ended with something typed on the page: the same person signs in again, and saves. */
  signInAgain = $state(false)
  question = $state.raw<Question | undefined>()
  /** Something a save did that nobody asked for. */
  note = $state<string | undefined>()

  /** Asked once: the server does not change under a page. */
  private synced: boolean | undefined
  /** Counts what was begun, so that an answer to something older is dropped. */
  private turn = 0
  private saving = false
  /** The document `data` shows, on the sync server: what a change is made on. */
  private held: Held | undefined
  /** The ids of what was made here and may not have arrived: the same again when it is saved again. */
  private readonly made = new Map<string, string>()

  constructor(
    private readonly server: Server,
    private readonly uploaded: () => Promise<Loaded> = loadBackup,
    /** Whether something on the page is changed and not saved. */
    private readonly isDirty: () => boolean = () => false,
  ) {}

  async refresh(): Promise<void> {
    await this.begin(async () => {
      this.synced ??= await this.server.isHere()
      return this.synced ? this.askServer() : { data: await this.uploaded() }
    })
  }

  /**
   * Somebody is back at the page. Whether there is anything new costs the
   * sync server next to nothing. Not while something is typed: what comes
   * would take its place, and the save brings the two together anyway.
   */
  async comeBack(): Promise<void> {
    if (!this.synced || this.asksToSignIn || this.loading || this.saving || this.isDirty()) return
    await this.begin(() => this.askServer(), () => !this.isDirty())
  }

  /** Signs in and loads, or says why not. */
  async signIn(user: string, password: string): Promise<string | undefined> {
    try {
      const refusal = await this.server.signIn(user, password)
      if (refusal !== undefined) return refusal
      // With something typed on the page nothing is loaded: only the session was gone.
      if (this.signInAgain) this.signInAgain = (await this.server.user()) !== this.user
      else await this.refresh()
    } catch (error) {
      return problemOf(error).message
    }
    if (!this.signInAgain && (!this.asksToSignIn || this.problem)) return undefined
    // Taken by the server and gone by the next request: the cookie is for HTTPS alone.
    return 'The server took the sign-in, but this browser did not keep it. Open the page with https:// in front.'
  }

  async signOut(): Promise<void> {
    await this.begin(async () => {
      await this.server.signOut()
      return signedOut
    })
  }

  /**
   * On the sync server: brings a save into the document there, and shows
   * what that is then, with what others did meanwhile. False when somebody
   * called it off or has to sign in again first; throws what went wrong.
   * Either way the page stays as it was.
   */
  async save(operations: SyncOperation[]): Promise<boolean> {
    const given = $state.snapshot(operations) as SyncOperation[]
    return this.write((document, making) => edited(document, given, making), { anew: given.some(({ op }) => op === 'mergeExercise') })
  }

  /** What an import would add to what the page shows, without adding it. */
  outlook({ arriving }: Unpacked, choice: ImportChoice): Brought | undefined {
    return this.held && broughtIn(this.held.document, arriving, choice)
  }

  /** The same for a backup: adds what of it is not there yet, its photos too. */
  async bring({ arriving, photos }: Unpacked, choice: ImportChoice): Promise<boolean> {
    const chosen = { ...choice }
    return this.write((document, making) => broughtIn(document, arriving, chosen, making).document, { anew: true, photos })
  }

  /** The days the server keeps a copy of. Nothing when somebody has to sign in again first, here and below. */
  async days(): Promise<Day[] | undefined> {
    return this.asked(this.server.days())
  }

  /** What an export is made from: what the page shows, or how it was at the end of a day. */
  async backup(day?: Day): Promise<BackupFile | undefined> {
    if (!day) return this.held && backupOf(this.held.document, new Date())
    const document = await this.asked(this.server.day(day.day))
    return document && backupOf(document, new Date(day.updatedAt))
  }

  /** The bytes of photos by the names a backup from here has for them. */
  async photos(names: string[]): Promise<Map<string, Uint8Array> | undefined> {
    const photos = new Map<string, Uint8Array>()
    for (const name of names) {
      const bytes = await this.asked(this.server.photo(photoHash(name)))
      if (!bytes) return undefined
      photos.set(name, bytes)
    }
    return photos
  }

  private async asked<T>(answer: Promise<T | undefined>): Promise<T | undefined> {
    const given = await answer
    this.signInAgain = given === undefined
    return given
  }

  private async write(
    make: (document: SyncDocument, making: Making) => SyncDocument, how: Pick<Writing, 'anew' | 'photos'>,
  ): Promise<boolean> {
    const held = this.held
    if (!held || !this.data) throw new Error('There is nothing to change yet.')
    const [turn, user] = [++this.turn, this.data.user]
    this.loading = false
    this.saving = true
    this.signInAgain = false
    this.note = undefined
    try {
      const making = { idFor: (record: string) => this.idFor(record) }
      const written = await write(this.server, held, (document) => make(document, making), {
        ask: (clashes) => this.ask(clashes), tidied: (document) => tidied(document), ...how,
      })
      // Signed out meanwhile: nothing of it is shown any more.
      if (turn !== this.turn) return false
      switch (written.kind) {
        case 'cancelled':
          return false
        case 'signedOut':
          this.signInAgain = true
          return false
        case 'written':
          this.made.clear()
          this.show(written.held, user)
          this.problem = undefined
          if (written.renamed.length > 0) {
            this.note = `Another device has an exercise of that name that logs something else. One of the two is called ${written.renamed.join(', ')} now.`
          }
          return true
      }
    } finally {
      this.saving = false
    }
  }

  private idFor(record: string): string {
    const id = this.made.get(record) ?? crypto.randomUUID()
    this.made.set(record, id)
    return id
  }

  private async ask(clashes: Clash[]): Promise<Choice | undefined> {
    try {
      return await new Promise<Choice | undefined>((answer) => (this.question = { clashes, answer }))
    } finally {
      this.question = undefined
    }
  }

  private show(held: Held, user: string) {
    this.held = held
    this.data = fromDocument(held.document, held.revision, user, this.server)
  }

  private async begin(work: () => Promise<Shown>, stillWanted: () => boolean = () => true): Promise<void> {
    const turn = ++this.turn
    this.loading = true
    let shown: Shown
    try {
      shown = await work()
    } catch (error) {
      shown = { data: this.data, held: this.held, user: this.user, asksToSignIn: this.asksToSignIn, problem: problemOf(error) }
    }
    if (turn !== this.turn) return
    this.loading = false
    if (!stillWanted()) return
    this.data = shown.data
    this.held = shown.held
    this.problem = shown.problem
    this.user = shown.user
    this.asksToSignIn = shown.asksToSignIn ?? false
    this.signInAgain = false
  }

  private async askServer(): Promise<Shown> {
    const user = await this.server.user()
    if (user === undefined) return signedOut
    // Somebody else than before has another document, not another revision of this one.
    const before = user === this.data?.user ? { data: this.data, held: this.held } : {}
    try {
      const answer = await this.server.document(before.held?.revision)
      switch (answer.kind) {
        case 'signedOut':
          return signedOut
        case 'unchanged':
          return { user, ...before }
        case 'empty':
          return { user, problem: nothingYet(this.server.origin) }
        case 'document': {
          const { revision, dataset } = answer
          const document: SyncDocument = tidied(answer.document)
          return { user, data: fromDocument(document, revision, user, this.server), held: { document, revision, dataset } }
        }
      }
    } catch (error) {
      return { user, ...before, problem: problemOf(error) }
    }
  }
}

function nothingYet(origin: string): Problem {
  return {
    message: 'There is nothing here yet.',
    hint: `In the iPhone app, connect Settings → Server to ${origin}. What is on the iPhone comes right after.`,
  }
}
