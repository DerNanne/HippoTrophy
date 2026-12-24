import { expect } from 'vitest'
import type { Choice, Clash } from '../src/lib/clashes'
import type { SyncDocument } from '../src/lib/document'
import { stateOf } from '../src/lib/inbox'
import { Page } from '../src/lib/page.svelte'
import { Server } from '../src/lib/server'
import type { SyncOperation } from '../src/lib/sync'
import { sample, withoutPhotos } from './documents'
import { browser, syncServer } from './syncServer'

/** The page signed in at the sync server itself, with an iPhone that writes in between. */

export type Send = ReturnType<typeof browser>['send']

export async function bench({ document = withoutPhotos(sample()), through = (send: Send): Send => send, config = {} as Parameters<typeof syncServer>[0] } = {}) {
  const server = await syncServer(config)
  const phone = await server.iPhone()
  await phone.write(document)
  const tab = browser(server.origin)
  const state = { dirty: false }
  const page = new Page(new Server(server.origin, through(tab.send)), () => Promise.reject(new Error('looked for a backup')), () => state.dirty)
  await page.refresh()
  expect(await page.signIn('alex', server.password)).toBeUndefined()
  tab.asked.length = 0
  /** What another device does to what is on the server. */
  const elsewhere = async (change: (document: SyncDocument) => void) => {
    const next = await phone.read()
    change(next)
    await phone.write(next)
  }
  /** What the page shows, as its editors have it. */
  const shown = () => stateOf(page.data!.file)
  const writes = () => tab.asked.filter((line) => line === 'PUT /api/data').length
  return { server, phone, tab, page, state, elsewhere, shown, writes }
}

export const nobodyAsks = (page: Page) => expect(page.question).toBeUndefined()

/** Saves, and answers the question that comes, once. */
export async function answering(page: Page, operations: SyncOperation[], choice: Choice | undefined): Promise<{ saved: boolean; clashes: Clash[] }> {
  const saving = page.save(operations)
  let clashes: Clash[] = []
  while (clashes.length === 0) {
    await new Promise((resolve) => setTimeout(resolve, 1))
    if (page.question) clashes = page.question.clashes
  }
  page.question!.answer(choice)
  const saved = await saving
  nobodyAsks(page)
  return { saved, clashes }
}
