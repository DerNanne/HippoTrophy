import { fromDocument, loadBackup, type Loaded } from './load'
import { problemOf, type Problem } from './problem'
import type { Server } from './server'

/** What an answer leaves the page with. */
interface Shown {
  data?: Loaded
  problem?: Problem
  user?: string
  asksToSignIn?: boolean
}

const signedOut: Shown = { asksToSignIn: true }

/**
 * What the page is about before any of its tabs: which server it is on, who
 * is signed in, what there is to show and what is wrong. What was loaded
 * stays when loading it anew fails, with the problem above it; it goes when
 * nobody is signed in any more.
 */
export class Page {
  data = $state<Loaded | undefined>()
  problem = $state<Problem | undefined>()
  loading = $state(false)
  /** Signed in at the sync server. Apache asks for the login itself, before there is a page. */
  user = $state<string | undefined>()
  asksToSignIn = $state(false)

  /** Asked once: the server does not change under a page. */
  private synced: boolean | undefined
  /** Counts what was begun, so that an answer to something older is dropped. */
  private turn = 0

  constructor(
    private readonly server: Server,
    private readonly backup: () => Promise<Loaded> = loadBackup,
  ) {}

  async refresh(): Promise<void> {
    await this.begin(async () => {
      this.synced ??= await this.server.isHere()
      return this.synced ? this.askServer() : { data: await this.backup() }
    })
  }

  /** Somebody is back at the page. Whether there is anything new costs the sync server next to nothing. */
  async comeBack(): Promise<void> {
    if (this.synced && !this.asksToSignIn && !this.loading) await this.refresh()
  }

  /** Signs in and loads, or says why not. */
  async signIn(user: string, password: string): Promise<string | undefined> {
    try {
      const refusal = await this.server.signIn(user, password)
      if (refusal !== undefined) return refusal
    } catch (error) {
      return problemOf(error).message
    }
    await this.refresh()
    if (!this.asksToSignIn || this.problem) return undefined
    // Taken by the server and gone by the next request: the cookie is for HTTPS alone.
    return 'The server took the sign-in, but this browser did not keep it. Open the page with https:// in front.'
  }

  async signOut(): Promise<void> {
    await this.begin(async () => {
      await this.server.signOut()
      return signedOut
    })
  }

  private async begin(work: () => Promise<Shown>): Promise<void> {
    const turn = ++this.turn
    this.loading = true
    let shown: Shown
    try {
      shown = await work()
    } catch (error) {
      shown = { data: this.data, user: this.user, asksToSignIn: this.asksToSignIn, problem: problemOf(error) }
    }
    if (turn !== this.turn) return
    this.data = shown.data
    this.problem = shown.problem
    this.user = shown.user
    this.asksToSignIn = shown.asksToSignIn ?? false
    this.loading = false
  }

  private async askServer(): Promise<Shown> {
    const user = await this.server.user()
    if (user === undefined) return signedOut
    // Somebody else than before has another document, not another revision of this one.
    const before = user === this.data?.user ? this.data : undefined
    try {
      const answer = await this.server.document(before?.synced?.revision)
      switch (answer.kind) {
        case 'signedOut':
          return signedOut
        case 'unchanged':
          return { user, data: before }
        case 'empty':
          return { user, problem: nothingYet(this.server.origin) }
        case 'document':
          return { user, data: fromDocument(answer.document, answer.revision, user, this.server) }
      }
    } catch (error) {
      return { user, data: before, problem: problemOf(error) }
    }
  }
}

function nothingYet(origin: string): Problem {
  return {
    message: 'There is nothing here yet.',
    hint: `In the iPhone app, connect Settings → Server to ${origin}. What is on the iPhone comes right after.`,
  }
}
