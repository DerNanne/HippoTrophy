import { readdirSync, readFileSync } from 'node:fs'
import { describe, expect, test } from 'vitest'
import type { Redirects, SyncDocument } from '../src/lib/document'
import { emptyReport, MergeError, mergeDocuments, resolved, same, union, type MergeReport } from '../src/lib/merge'

/**
 * The merge of two versions of a document, on the cases the app merges: a
 * file each in `export/merge/`, with the three documents and what the app
 * makes of them — see export/README.md. What each case is there to show, the
 * app's `DocumentMergeTests` says; here the two only have to agree.
 */
interface Case {
  name: string
  base: SyncDocument
  own: SyncDocument
  server: SyncDocument
  /** Absent where the merge ends with `problem`. */
  result?: SyncDocument
  report?: MergeReport
  problem?: { kind: string; record: string }
}

const folder = new URL('../../../export/merge/', import.meta.url)
const cases: Case[] = readdirSync(folder)
  .filter((name) => name.endsWith('.json'))
  .sort()
  .map((name) => JSON.parse(readFileSync(new URL(name, folder), 'utf8')) as Case)
const mergeable = cases.filter((item) => item.result !== undefined)

const copy = <T>(value: T): T => JSON.parse(JSON.stringify(value)) as T
/** Without what depends on the side: the stamps, and who wrote, which is the server's to say. */
const withoutStamps = (document: SyncDocument) => ({ ...document, stamps: undefined, writes: undefined })

test('the cases are there', () => {
  expect(cases.length).toBeGreaterThanOrEqual(33)
  expect(cases.length - mergeable.length).toBe(1)
})

describe('agrees with the app', () => {
  test.each(cases)('$name', (item) => {
    if (item.problem !== undefined) {
      let thrown: unknown
      try {
        mergeDocuments(item.base, item.own, item.server)
      } catch (error) {
        thrown = error
      }
      expect(thrown).toBeInstanceOf(MergeError)
      expect({ kind: (thrown as MergeError).kind, record: (thrown as MergeError).record }).toEqual(item.problem)
      return
    }
    const { result, report } = mergeDocuments(item.base, item.own, item.server)
    expect(result).toEqual(item.result)
    expect(report).toEqual(item.report)
    // And as the merge itself compares: nothing there that should not be.
    expect(same(result, item.result)).toBe(true)
  })
})

describe('what holds of every case', () => {
  test('nothing given is changed', () => {
    for (const item of mergeable) {
      const before = copy([item.base, item.own, item.server])
      mergeDocuments(item.base, item.own, item.server)
      expect([item.base, item.own, item.server], item.name).toEqual(before)
    }
  })

  test('a document merged with itself is itself', () => {
    for (const item of mergeable) {
      const { result, report } = mergeDocuments(item.base, item.base, item.base)
      expect(result, item.name).toEqual(item.base)
      expect(report, item.name).toEqual(emptyReport())
    }
  })

  test('without a change here the server\'s comes out', () => {
    for (const item of mergeable) {
      const settled = mergeDocuments(item.server, item.server, item.server).result
      const { result, report } = mergeDocuments(item.base, item.base, item.server)
      expect(result, item.name).toEqual(settled)
      expect([report.conflicts, report.kept], item.name).toEqual([[], []])
    }
  })

  test('without a change there this device\'s comes out', () => {
    for (const item of mergeable) {
      const settled = mergeDocuments(item.own, item.own, item.own).result
      const { result, report } = mergeDocuments(item.base, item.own, item.base)
      expect(withoutStamps(result), item.name).toEqual(withoutStamps(settled))
      expect({ ...report, folded: [], renamed: [] }, item.name).toEqual(emptyReport())
    }
  })

  test('a second merge changes nothing', () => {
    for (const item of mergeable) {
      const first = mergeDocuments(item.base, item.own, item.server).result
      expect(mergeDocuments(item.server, first, item.server).result, `${item.name}, before the upload`).toEqual(first)
      const after = mergeDocuments(first, first, first)
      expect(after.result, `${item.name}, after the upload`).toEqual(first)
      expect(after.report, item.name).toEqual(emptyReport())
      expect(mergeDocuments(item.server, item.server, first).result, `${item.name}, on the other device`).toEqual(first)
      expect(mergeDocuments(item.base, item.base, first).result, `${item.name}, on a third device`).toEqual(first)
    }
  })

  test('swapping the sides gives the same, unless two stamps are the same', () => {
    const tie = 'the same workout changed on both sides at the same moment'
    for (const item of mergeable.filter((item) => item.name !== tie)) {
      const one = mergeDocuments(item.base, item.own, item.server)
      const other = mergeDocuments(item.base, item.server, item.own)
      expect(withoutStamps(one.result), item.name).toEqual(withoutStamps(other.result))
      expect(one.report.conflicts.map((conflict) => conflict.record), item.name).toEqual(other.report.conflicts.map((conflict) => conflict.record))
      expect([one.report.folded, one.report.renamed], item.name).toEqual([other.report.folded, other.report.renamed])
    }
  })
})

test('who wrote is the server\'s to say', () => {
  const item = mergeable.find((item) => item.name === 'who wrote is the servers to say')!
  expect(mergeDocuments(item.base, item.own, item.server).result.writes).toEqual(item.server.writes)
})

describe('redirects', () => {
  const none = (): Redirects => ({ exercises: {}, gyms: {}, machines: {} })

  test('two redirects of one id are settled the same way on both sides', () => {
    const one = { ...none(), gyms: { c3: 'c2' } }
    const other = { ...none(), gyms: { c3: 'c1' } }
    expect(union([one, other])).toEqual(union([other, one]))
    expect(union([one, other]).gyms.c3).toBe('c1')
  })

  test('fields follow a chain of redirects', () => {
    const redirects: Redirects = {
      ...none(),
      exercises: {
        e1: { into: { own: 'e2' }, fields: [{ from: 'a', to: 'b' }, { from: 'kept' }] },
        e2: { into: { catalog: 'pull-up' }, fields: [{ from: 'b', to: 'weight' }, { from: 'kept', to: 'reps' }] },
      },
    }
    expect(resolved(redirects).exercises.e1).toEqual({
      into: { catalog: 'pull-up' },
      fields: [{ from: 'a', to: 'weight' }, { from: 'kept', to: 'reps' }],
    })
  })

  test('a chain of gyms that leads back is no document', () => {
    expect(() => resolved({ ...none(), gyms: { c1: 'c2', c2: 'c1' } })).toThrow(MergeError)
  })
})

describe('comparing records', () => {
  test('what is not there and what is undefined are the same', () => {
    expect(same({ name: 'Legs', gym: undefined }, { name: 'Legs' })).toBe(true)
    expect(same({ name: 'Legs' }, { name: 'Legs', gym: 'c1' })).toBe(false)
  })

  test('the order of a list counts, the order of keys does not', () => {
    expect(same({ a: 1, b: [1, 2] }, { b: [1, 2], a: 1 })).toBe(true)
    expect(same([1, 2], [2, 1])).toBe(false)
    expect(same([1, 2], [1, 2, 3])).toBe(false)
  })

  test('a list is not a table', () => {
    expect(same([], {})).toBe(false)
    expect(same(null, {})).toBe(false)
  })
})
