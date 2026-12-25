import { fileURLToPath } from 'node:url'
import type { Plugin } from 'vite'
import { defineConfig } from 'vitest/config'
import { svelte } from '@sveltejs/vite-plugin-svelte'
import { readableFormats } from './src/lib/document'

/** The repository: the page takes the body outlines from export/ and the pictograms from the app's assets. */
const repository = fileURLToPath(new URL('../..', import.meta.url))

/** What the build says about itself, beside the page: the sync formats it reads. The server reads this file. */
function describeBuild(): Plugin {
  return {
    name: 'hippotrophy-describe-build',
    generateBundle() {
      this.emitFile({ type: 'asset', fileName: 'web-app.json', source: JSON.stringify({ syncFormat: readableFormats }) + '\n' })
    },
  }
}

/** The server checks that a write comes from its own page, so it has to hear the name the browser asked for. */
const api = { target: process.env.WEB_DEV_TARGET ?? 'http://127.0.0.1:8080', changeOrigin: false }

export default defineConfig({
  plugins: [svelte(), describeBuild()],
  // In development the page comes from Vite and the data from a server, the
  // container's or one run from its sources (../server, `npm run dev`).
  server: { fs: { allow: [repository] }, proxy: { '/api': api } },
  test: { include: ['test/**/*.test.ts'] },
})
