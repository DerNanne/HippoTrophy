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

export const router = $state({ route: parse(location.hash) })
addEventListener('hashchange', () => { router.route = parse(location.hash) })

export function go(route: Route) {
  location.hash = href(route)
}
