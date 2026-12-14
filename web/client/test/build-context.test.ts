import { readdirSync, readFileSync } from 'node:fs'
import { expect, test } from 'vitest'

/**
 * The image is built with these tests run inside it (`web/Dockerfile`), and
 * all it holds of the iPhone app is `export/` and the pictograms — see
 * `.dockerignore` at the root. A test that reads anything else of the app
 * passes here and fails there, where nobody looks until the image is built.
 */
test('the tests read nothing of the app but export/', () => {
  const folder = new URL('./', import.meta.url)
  const beyond = readdirSync(folder)
    .filter((name) => name.endsWith('.ts'))
    .flatMap((name) => {
      const paths = readFileSync(new URL(name, folder), 'utf8').match(/\.\.\/\.\.\/\.\.\/[\w./${}-]*/g) ?? []
      return paths.filter((path) => !path.startsWith('../../../export/')).map((path) => `${name}: ${path}`)
    })
  expect(beyond).toEqual([])
})
