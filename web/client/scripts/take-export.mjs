// Takes over the app's export/ — see app/export/README.md. Run after the app
// wrote it anew: the outlines go into the page, the backup and its
// expectations into the tests. And the catalog's pictograms, from the app's
// assets, into the page as they are.
import { copyFileSync, mkdirSync, readdirSync, rmSync } from 'node:fs'

const from = new URL('../../../app/export/', import.meta.url)
copyFileSync(new URL('outlines.json', from), new URL('../src/lib/outlines.json', import.meta.url))
for (const name of ['coverage-backup.json', 'coverage-expected.json', 'coverage-sync-templates.json', 'coverage-sync-workouts.json', 'coverage-sync-exercises.json', 'coverage-sync-gyms.json', 'coverage-sync-merges.json']) {
  copyFileSync(new URL(name, from), new URL(`../test/export/${name}`, import.meta.url))
}

const assets = new URL('../../../app/HippoTrophy/Resources/Assets.xcassets/Pictograms/', import.meta.url)
const pictograms = new URL('../public/pictograms/', import.meta.url)
rmSync(pictograms, { recursive: true, force: true })
mkdirSync(pictograms, { recursive: true })
for (const set of readdirSync(assets).filter((n) => n.startsWith('pictogram-') && n.endsWith('.imageset'))) {
  const key = set.slice('pictogram-'.length, -'.imageset'.length)
  copyFileSync(new URL(`${set}/pictogram-${key}.svg`, assets), new URL(`${key}.svg`, pictograms))
}
console.log('Took over app/export/ and the pictograms.')
