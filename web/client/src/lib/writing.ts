import { EditError } from './applying'
import { clashes, decided, type Choice, type Clash } from './clashes'
import { photosOf, type SyncDocument } from './document'
import { shapeOf } from './contents'
import { mergeDocuments, same } from './merge'
import { LoadError } from './problem'
import { replaced, type Server } from './server'

/** A document as the server has it: which revision of which of its datasets. */
export interface Held {
  document: SyncDocument
  revision: string
  dataset: string
}

export type Written =
  | { kind: 'written'; held: Held; /** Exercises that got a number: another device had one of that name that logs something else. */ renamed: string[] }
  | { kind: 'signedOut' }
  /** Asked which version to keep, somebody chose neither. Nothing was written. */
  | { kind: 'cancelled' }

/** How often to begin again when others keep writing. They would have to be quick. */
const rounds = 6

export interface Writing {
  ask: (clashes: Clash[]) => Promise<Choice | undefined>
  /** Puts a document from the server the way the page reads it. */
  tidied: (document: SyncDocument) => SyncDocument
  /**
   * Whether the change is made anew on what others wrote meanwhile, instead
   * of being merged with it: for one that is about whatever there is, not
   * about a record somebody looked at. Two exercises merged take along what
   * was logged a minute ago, and an import adds what is still missing.
   */
  anew?: boolean
  /** Photos the change names and the server may not have, by their hash. */
  photos?: Map<string, Uint8Array>
}

/**
 * Brings one save to the server: `make` puts the change into a document, at
 * first into the one the page was showing. If the server has moved on, what
 * others did is merged in and the write tried again; `ask` is called when
 * they changed the same record.
 *
 * Nothing on the page is touched here: after anything but `written` it is as
 * it was, and the save can be made again. That is also the answer to an
 * answer that got lost. The same change made on the same base finds itself
 * on the server, and there is nothing left to write.
 */
export async function write(
  server: Server, held: Held, make: (document: SyncDocument) => SyncDocument, { ask, tidied, anew = false, photos = new Map() }: Writing,
): Promise<Written> {
  let there = held
  let sides = { base: held.document, own: make(held.document) }
  // This save's order of the shelf stands: it is one drag, not a workout
  // somebody could lose, and it is what was done last.
  const reordered = !same(sides.own.templateOrder, held.document.templateOrder)
  const arrived = new Set<string>()
  for (let left = rounds; left > 0; ) {
    const base = reordered ? { ...sides.base, templateOrder: there.document.templateOrder } : sides.base
    const { result, report } = mergeDocuments(base, sides.own, there.document)
    const open = clashes(report, sides.base, sides.own, there.document)
    if (open.length > 0) {
      const choice = await ask(open)
      if (choice === undefined) return { kind: 'cancelled' }
      sides = decided(choice, open, { ...sides, server: there.document })
      continue
    }
    // One made anew takes care of what is logged itself: a merge moves it, and a field an import adds is only empty there.
    if (!anew) refuseNewShapeInUse(sides, result)
    const renamed = report.renamed.map(({ name }) => name)
    if (same(result, there.document)) return { kind: 'written', held: there, renamed }

    // The server takes no document that names a photo it does not have. It has those of the one before.
    for (const hash of photosOf(there.document)) arrived.add(hash)
    for (const hash of photosOf(result)) {
      const bytes = arrived.has(hash) ? undefined : photos.get(hash)
      if (bytes && !(await server.addPhoto(hash, bytes))) return { kind: 'signedOut' }
      arrived.add(hash)
    }
    const answer = await server.write(result, there)
    switch (answer.kind) {
      case 'written':
        return { kind: 'written', held: { document: result, revision: answer.revision, dataset: there.dataset }, renamed }
      case 'signedOut':
        return answer
      case 'outdated': {
        left -= 1
        const news = await server.document()
        if (news.kind === 'signedOut') return news
        if (news.kind !== 'document' || news.dataset !== held.dataset) throw replaced()
        there = { document: tidied(news.document), revision: news.revision, dataset: news.dataset }
        if (anew) sides = { base: there.document, own: remade(make, there.document) }
      }
    }
  }
  throw new LoadError('Other devices are writing at the same time.', 'Save again in a moment.')
}

/** The page still shows what was there before. */
function remade(make: (document: SyncDocument) => SyncDocument, document: SyncDocument): SyncDocument {
  try {
    return make(document)
  } catch (error) {
    if (error instanceof EditError) throw new LoadError(error.message, 'Another device changed something since this page was loaded. Reload it to see what.')
    throw error
  }
}

/**
 * How an exercise logs its sets changes here only while nothing is logged
 * with it: the web app does not carry logged sets along. If another device
 * has logged some meanwhile, it cannot change any more.
 */
function refuseNewShapeInUse({ base, own }: { base: SyncDocument; own: SyncDocument }, result: SyncDocument) {
  for (const [id, exercise] of Object.entries(own.exercises)) {
    const before = base.exercises[id]
    if (!before || same(shapeOf(before), shapeOf(exercise))) continue
    const sessions = [...Object.values(result.workouts), ...Object.values(result.templates)]
    if (sessions.some((session) => session.exercises.some((entry) => entry.exercise.own === id))) {
      throw new EditError(`${exercise.name} has sets logged on another device now; how it logs them changes on the iPhone.`)
    }
  }
}
