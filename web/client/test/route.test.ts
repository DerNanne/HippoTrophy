import { afterEach, beforeEach, expect, test, vi } from 'vitest'

/**
 * As much of a browser as the router sees: a history, and what moves along
 * it. It says which entry it is at, unless it is an older one.
 */
function browser(start = '', { saysWhere = true } = {}) {
  let entries = [start]
  let at = 0
  let listeners: (() => void)[] = []
  const moved = () => listeners.forEach((listener) => listener())
  const push = (hash: string) => {
    entries = [...entries.slice(0, at + 1), hash]
    at += 1
  }
  class Field {
    constructor(readonly blur: () => void) {}
  }
  const page = { activeElement: undefined as Field | undefined }
  const asked: string[] = []
  const tab = {
    asked,
    /** What somebody says when they are asked. */
    answer: false,
    addresses: () => entries.map((hash, i) => (i === at ? `>${hash}` : hash)),
    /** A click on a link, or an address typed in. To the address it is at already, a browser adds no entry. */
    follow(hash: string) {
      if (hash !== entries[at]) push(hash)
      moved()
    },
    /** Back and Forward, which take effect only later, as in a browser. */
    async go(by: number) {
      await Promise.resolve()
      if (by === 0) throw new Error('A browser would load the page anew.')
      if (entries[at + by] === undefined) return
      at += by
      moved()
      await settled()
    },
    /** Loads the page anew where it is: the entries stay, the page knows nothing any more. */
    async load() {
      listeners = []
      vi.resetModules()
      return { ...(await import('../src/lib/route.svelte')), ...(await import('../src/lib/saving.svelte')) }
    },
    /** Somebody is typing into a field that hands over what is in it once it is left. */
    typesInto: (handOver: () => void) => (page.activeElement = new Field(handOver)),
  }
  vi.stubGlobal('location', { get hash() { return entries[at] } })
  vi.stubGlobal('history', {
    pushState: (_: unknown, __: string, hash: string) => push(hash),
    replaceState: (_: unknown, __: string, hash: string) => { entries[at] = hash },
    go: (by: number) => void tab.go(by),
  })
  vi.stubGlobal('navigation', saysWhere ? { get currentEntry() { return { index: at } } } : undefined)
  vi.stubGlobal('addEventListener', (type: string, listener: () => void) => { if (type === 'popstate') listeners.push(listener) })
  vi.stubGlobal('document', page)
  vi.stubGlobal('HTMLInputElement', Field)
  vi.stubGlobal('confirm', (question: string) => { asked.push(question); return tab.answer })
  return tab
}

const settled = () => new Promise((resolve) => setTimeout(resolve))
const question = 'Leave without saving your changes?'

let tab: ReturnType<typeof browser>
beforeEach(() => { tab = browser('#/workouts') })
afterEach(() => vi.unstubAllGlobals())

/** From the list to a workout, and something typed there. */
async function typing() {
  const page = await tab.load()
  tab.follow('#/workouts/A')
  page.saving.dirty = true
  return page
}

test('with nothing typed the page goes along, and nobody is asked', async () => {
  const { router } = await tab.load()
  tab.follow('#/workouts/A')
  expect(router.route).toEqual({ page: 'workouts', id: 'A' })
  await tab.go(-1)
  expect(router.route).toEqual({ page: 'workouts', id: undefined })
  await tab.go(1)
  expect(router.route).toEqual({ page: 'workouts', id: 'A' })
  expect(tab.asked).toEqual([])
})

test('Back asks before what is typed is lost, and is taken back with no', async () => {
  const { router } = await typing()
  await tab.go(-1)
  expect(tab.asked).toEqual([question])
  expect(router.route).toEqual({ page: 'workouts', id: 'A' })
  expect(tab.addresses()).toEqual(['#/workouts', '>#/workouts/A'])
})

test('and goes back with yes', async () => {
  const { router } = await typing()
  tab.answer = true
  await tab.go(-1)
  expect(tab.asked).toEqual([question])
  expect(router.route).toEqual({ page: 'workouts', id: undefined })
  expect(tab.addresses()).toEqual(['>#/workouts', '#/workouts/A'])
})

test('Forward, a link and an address typed in ask the same way and leave the history as it was', async () => {
  const { router, saving } = await tab.load()
  tab.follow('#/workouts/A')
  tab.follow('#/exercises')
  await tab.go(-1)
  saving.dirty = true
  await tab.go(1)
  expect(tab.asked).toHaveLength(1)
  expect(tab.addresses()).toEqual(['#/workouts', '>#/workouts/A', '#/exercises'])
  tab.follow('#/gyms')
  await settled()
  expect(tab.asked).toHaveLength(2)
  expect(router.route).toEqual({ page: 'workouts', id: 'A' })
  // Back leads to where it led before, not to where nobody wanted to go.
  expect(tab.addresses()).toEqual(['#/workouts', '>#/workouts/A', '#/gyms'])
})

test('several steps at once are taken back as one', async () => {
  const { router, saving } = await tab.load()
  for (const address of ['#/exercises', '#/gyms', '#/templates/T']) tab.follow(address)
  saving.dirty = true
  await tab.go(-3)
  expect(tab.asked).toEqual([question])
  expect(router.route).toEqual({ page: 'templates', id: 'T' })
  expect(tab.addresses().at(-1)).toBe('>#/templates/T')
})

test('the way back is known in a tab with a past: older than the page, and with one address twice', async () => {
  await tab.load()
  for (const address of ['#/gyms', '#/workouts', '#/gyms', '#/workouts/A']) tab.follow(address)
  const { router, saving } = await tab.load()
  await tab.go(-1)
  await tab.go(-2)
  saving.dirty = true
  await tab.go(-1)
  expect(tab.asked).toEqual([question])
  expect(router.route).toEqual({ page: 'gyms', id: undefined })
  expect(tab.addresses()).toEqual(['#/workouts', '>#/gyms', '#/workouts', '#/gyms', '#/workouts/A'])
})

test('a link to where the page is asks nothing', async () => {
  const { router } = await typing()
  tab.follow('#/workouts/A')
  expect(tab.asked).toEqual([])
  expect(router.route).toEqual({ page: 'workouts', id: 'A' })
})

test('a browser that does not say where it is gets the address back as a new entry', async () => {
  tab = browser('#/workouts', { saysWhere: false })
  const { router } = await typing()
  await tab.go(-1)
  expect(tab.asked).toEqual([question])
  expect(router.route).toEqual({ page: 'workouts', id: 'A' })
  expect(tab.addresses()).toEqual(['#/workouts', '>#/workouts/A'])
  tab.answer = true
  await tab.go(-1)
  expect(router.route).toEqual({ page: 'workouts', id: undefined })
})

test('a number still being typed counts, though its field has not handed it over', async () => {
  const { saving } = await tab.load()
  tab.follow('#/workouts/A')
  tab.typesInto(() => { saving.dirty = true })
  await tab.go(-1)
  expect(tab.asked).toEqual([question])
})

test('where the page goes by itself it has asked already', async () => {
  const { go, router, stay } = await typing()
  go({ page: 'workouts', id: 'new' })
  expect(router.route).toEqual({ page: 'workouts', id: 'new' })
  go({ page: 'workouts', id: 'new' })
  expect(tab.addresses()).toEqual(['#/workouts', '#/workouts/A', '>#/workouts/new'])
  stay({ page: 'workouts', id: 'B' })
  expect(router.route).toEqual({ page: 'workouts', id: 'B' })
  expect(tab.addresses()).toEqual(['#/workouts', '#/workouts/A', '>#/workouts/B'])
  expect(tab.asked).toEqual([])
})

test('what went wrong with a save stays while the page does, and is gone with it', async () => {
  const { saving } = await typing()
  saving.problem = 'The server could not be reached.'
  await tab.go(-1)
  expect(saving.problem).toBe('The server could not be reached.')
  tab.answer = true
  await tab.go(-1)
  expect(saving.problem).toBeUndefined()
})
