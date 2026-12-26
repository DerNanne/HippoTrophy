import { mayLeave, saving } from './saving.svelte'

/** Where the page is, in the hash: `#/workouts/<id>`, `#/exercises/<identity>`, `#/statistics/<muscle>`, `#/templates/<id>`. */
export type Route =
  | { page: 'overview' }
  | { page: 'workouts'; id?: string }
  | { page: 'exercises'; identity?: string }
  | { page: 'statistics'; muscle?: string }
  | { page: 'templates'; id?: string }
  | { page: 'gyms'; id?: string }

function parse(hash: string): Route {
  const [page, ...rest] = hash.replace(/^#\/?/, '').split('/')
  const id = rest.length ? decodeURIComponent(rest.join('/')) : undefined
  switch (page) {
    case 'workouts': return { page, id }
    case 'exercises': return { page, identity: id }
    // `muscles` was the page's name before it took the app's.
    case 'statistics': case 'muscles': return { page: 'statistics', muscle: id }
    case 'templates': return { page, id }
    case 'gyms': return { page, id }
    default: return { page: 'overview' }
  }
}

export function href(route: Route): string {
  switch (route.page) {
    case 'overview': return '#/'
    case 'workouts': return route.id ? `#/workouts/${encodeURIComponent(route.id)}` : '#/workouts'
    case 'exercises': return route.identity ? `#/exercises/${encodeURIComponent(route.identity)}` : '#/exercises'
    case 'statistics': return route.muscle ? `#/statistics/${encodeURIComponent(route.muscle)}` : '#/statistics'
    case 'templates': return route.id ? `#/templates/${encodeURIComponent(route.id)}` : '#/templates'
    case 'gyms': return route.id ? `#/gyms/${encodeURIComponent(route.id)}` : '#/gyms'
  }
}

/** The address the page is at, and which entry of the browser's history that is, where the browser says so. */
let address = location.hash
let entry = currentEntry()

function currentEntry(): number | undefined {
  return globalThis.navigation?.currentEntry?.index
}

export const router = $state({ route: parse(address) })

function arrive(hash: string) {
  address = hash
  entry = currentEntry()
  router.route = parse(hash)
  // What went wrong with a save was about what stood here before.
  saving.problem = undefined
}

// A link, Back, Forward, an address typed in: the browser is there already when it says so.
addEventListener('popstate', () => {
  if (location.hash === address) entry = currentEntry()
  else if (mayLeave()) arrive(location.hash)
  else takeBack()
})

/** Back to the address the page is still at: as many steps as it took, or else as a new entry. */
function takeBack() {
  const steps = Number(entry) - Number(currentEntry())
  if (steps) history.go(steps)
  else history.pushState(null, '', address)
}

/** Where the page goes by itself. Whoever calls this has asked, if there was something to ask. */
export function go(route: Route) {
  const hash = href(route)
  if (hash === address) return
  history.pushState(null, '', hash)
  arrive(hash)
}

/** Puts what is shown already into the address, in place of the one it was shown under. */
export function stay(route: Route) {
  history.replaceState(null, '', href(route))
  arrive(href(route))
}
