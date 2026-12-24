import { type Zone } from './calendar'
import type { SyncDocument } from './document'
import { isLater, same, shelved } from './merge'
import { syncDate } from './sync'
import { exerciseKey } from './training'

/** A change that does not fit what there is. Said to whoever made it. */
export class EditError extends Error {}

/** The records a change here can be about, by their table. */
export type Kind = 'exercises' | 'machines' | 'gyms' | 'templates' | 'workouts' | 'measurements' | 'catalogSettings'
/** Those found by their name: one name is one of them. */
export type Named = 'exercises' | 'machines' | 'gyms'

export interface Making {
  /** When: the stamp of every record that changes. */
  at?: Date
  /** Where a planned day is a day. */
  zone?: Zone
  /**
   * The id of a record made here, by its kind and name. Whoever sends a save
   * again gives the same one again, or the record would be there twice.
   */
  idFor?: (record: string) => string
}

/**
 * A document being changed: the one it began with stays as it is, and a
 * record that says something else than before gets a stamp.
 */
export class Draft {
  protected readonly next: SyncDocument
  protected readonly zone: Zone
  protected readonly idFor: (record: string) => string
  private readonly now: string
  private order: string[] | undefined

  constructor(document: SyncDocument, { at = new Date(), zone = 'local', idFor = () => crypto.randomUUID() }: Making) {
    const { stamps } = document
    this.next = {
      ...document,
      exercises: { ...document.exercises }, machines: { ...document.machines }, gyms: { ...document.gyms },
      templates: { ...document.templates }, workouts: { ...document.workouts },
      measurements: { ...document.measurements }, catalogSettings: { ...document.catalogSettings },
      stamps: {
        ...stamps,
        exercises: { ...stamps.exercises }, machines: { ...stamps.machines }, gyms: { ...stamps.gyms },
        templates: { ...stamps.templates }, workouts: { ...stamps.workouts },
        measurements: { ...stamps.measurements }, catalogSettings: { ...stamps.catalogSettings },
      },
    }
    this.now = syncDate(at)
    this.zone = zone
    this.idFor = idFor
  }

  finished(): SyncDocument {
    if (this.order) {
      const order = shelved(this.order, this.next)
      // A template made or restored stands first by itself. Saying so anyway
      // would be a new order, over one another device may have given.
      if (!same(order, shelved(this.next.templateOrder, this.next))) {
        this.next.templateOrder = order
        this.next.stamps.templateOrder = this.stamp(this.next.stamps.templateOrder)
      }
    }
    return this.next
  }

  protected putOrder(ids: string[]) {
    this.order = ids
  }

  protected put<K extends Kind>(kind: K, id: string, record: SyncDocument[K][string]) {
    const table = this.next[kind] as Record<string, SyncDocument[K][string]>
    if (same(table[id], record)) return
    table[id] = record
    const stamps: Record<string, string> = this.next.stamps[kind]
    stamps[id] = this.stamp(stamps[id])
  }

  protected remove(kind: Kind, id: string) {
    delete this.next[kind][id]
    delete this.next.stamps[kind][id]
  }

  protected find(kind: Named, name: string): string | undefined {
    const key = exerciseKey(name)
    return Object.keys(this.next[kind]).sort().find((id) => exerciseKey(this.next[kind][id]!.name) === key)
  }

  /** Now, but never before the change this one was made on: a clock may be behind. */
  private stamp(before: string | undefined): string {
    return isLater(before, this.now) ? before! : this.now
  }
}

/**
 * Sets in the order the app reads them: the first of each side, the second
 * of each side, … Within a side they stay as given.
 */
export function inReadingOrder<T extends { side: string }>(sets: T[]): T[] {
  const counted = new Map<string, number>()
  return sets
    .map((set) => {
      const number = (counted.get(set.side) ?? 0) + 1
      counted.set(set.side, number)
      return { number, set }
    })
    .sort((a, b) => a.number - b.number || (a.set.side < b.set.side ? -1 : a.set.side > b.set.side ? 1 : 0))
    .map(({ set }) => set)
}
