import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import type { Plugin } from 'vite'
import { defineConfig } from 'vitest/config'
import { svelte } from '@sveltejs/vite-plugin-svelte'
import { readableFormats } from './src/lib/document'

/** The login from ../.env, for the dev server to pass on to the container. */
function devLogin(): string | undefined {
  try {
    const env = Object.fromEntries(
      readFileSync(new URL('../.env', import.meta.url), 'utf8')
        .split('\n')
        .filter((line) => line.includes('=') && !line.startsWith('#'))
        .map((line) => [line.slice(0, line.indexOf('=')).trim(), line.slice(line.indexOf('=') + 1).trim()]),
    )
    if (!env.HIPPOTROPHY_USER || !env.HIPPOTROPHY_PASSWORD) return undefined
    return 'Basic ' + Buffer.from(`${env.HIPPOTROPHY_USER}:${env.HIPPOTROPHY_PASSWORD}`).toString('base64')
  } catch {
    return undefined
  }
}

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

const target = process.env.WEB_DEV_TARGET ?? 'http://127.0.0.1:8080'
const login = devLogin()
const proxy = { target, changeOrigin: true, headers: login ? { Authorization: login } : {} }
/** The sync server checks that a write comes from its own page, so it has to hear the name the browser asked for. */
const api = { target, changeOrigin: false }

export default defineConfig({
  plugins: [svelte(), describeBuild()],
  // In development the page comes from Vite and the data from the running
  // container, signed in with the login from ../.env, or from a sync server
  // (../server, `npm run dev`), where one signs in on the page.
  server: { fs: { allow: [repository] }, proxy: { '/dav': proxy, '/whoami': proxy, '/api': api } },
  test: { include: ['test/**/*.test.ts'] },
})
