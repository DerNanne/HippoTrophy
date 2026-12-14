/**
 * The catalog's pictograms, from where the app keeps them: one SVG for each
 * catalog key in its asset catalog. Vite takes them into the build as files
 * of their own, so there is no copy here to keep current.
 */
const files = import.meta.glob<string>(
  '../../../../HippoTrophy/Resources/Assets.xcassets/Pictograms/*.imageset/pictogram-*.svg',
  { eager: true, query: '?no-inline', import: 'default' },
)

const start = '/pictogram-'
const byKey = new Map(
  Object.entries(files).map(([path, url]) => [path.slice(path.lastIndexOf(start) + start.length, -'.svg'.length), url]),
)

/** Where the pictogram of a catalog exercise is; none for a key the app draws nothing for. */
export function pictogram(catalogKey: string): string | undefined {
  return byKey.get(catalogKey)
}
