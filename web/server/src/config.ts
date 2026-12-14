import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { scryptCost, type ScryptCost } from './accounts.ts'
import { readJSON } from './files.ts'
import { lifetimes, type Lifetimes } from './sessions.ts'
import type { Step } from './store.ts'

export interface Limits {
  /** The document, gzipped. */
  data: number
  /** The first line of a write: the list of photos. */
  envelope: number
  photo: number
}

export interface Attempts {
  /** Wrong logins from one address or for one name … */
  limit: number
  /** … in this many milliseconds, and the next ones wait. */
  window: number
  /** Passwords are checked one at a time. This many logins waiting for that, and the next is told to come back. */
  waiting: number
}

export interface FormatRange {
  min: number
  max: number
}

export interface Config {
  dataFolder: string
  /** The built web app. Without one the server answers under /api only. */
  publicFolder: string | undefined
  version: string
  commit: string | undefined
  /** The sync formats the built web app reads; unknown without a web app. */
  webFormats: FormatRange | undefined
  limits: Limits
  /**
   * An upload is held in memory until it is on the disk. This many bytes of
   * uploads at once, all accounts together, and the next is told to come back.
   */
  uploadsHeld: number
  /** Off only for development on plain HTTP: a browser sends a `Secure` cookie over HTTPS alone. */
  secureCookie: boolean
  /** Behind a reverse proxy: the address a login comes from is the last one in X-Forwarded-For. */
  trustProxy: boolean
  lifetimes: Lifetimes
  attempts: Attempts
  scrypt: ScryptCost
  /** The daily copies kept. */
  keepDays: number
  now: () => Date
  log: (line: string) => void
  /** For tests only: called where a write can be cut off. */
  interrupt?: (step: Step) => void
}

const mebibyte = 1024 * 1024

export function defaults(dataFolder: string): Config {
  return {
    dataFolder,
    publicFolder: undefined,
    version: ownVersion(),
    commit: undefined,
    webFormats: undefined,
    limits: { data: 16 * mebibyte, envelope: mebibyte, photo: 10 * mebibyte },
    uploadsHeld: 96 * mebibyte,
    secureCookie: true,
    trustProxy: false,
    lifetimes,
    attempts: { limit: 10, window: 15 * 60 * 1000, waiting: 16 },
    scrypt: scryptCost,
    keepDays: 14,
    now: () => new Date(),
    log: (line) => console.log(line),
  }
}

/** The version in package.json, one folder above this file whether it runs from src/ or from dist/. */
function ownVersion(): string {
  const text = readFileSync(new URL('../package.json', import.meta.url), 'utf8')
  return (JSON.parse(text) as { version: string }).version
}

export interface Settings {
  config: Config
  host: string
  port: number
  /** The account to make if there is none yet. */
  first: { name: string; password: string } | undefined
}

/**
 * The settings from the environment. The port is not HIPPOTROPHY_PORT: that
 * one is the port on the host in compose.yaml, and the container gets all of
 * .env.
 */
export async function fromEnvironment(env: NodeJS.ProcessEnv): Promise<Settings> {
  const config = defaults(env.HIPPOTROPHY_DATA || './data')
  config.publicFolder = env.HIPPOTROPHY_PUBLIC || undefined
  config.commit = env.HIPPOTROPHY_COMMIT || undefined
  config.webFormats = config.publicFolder === undefined ? undefined : await webFormats(config.publicFolder)
  config.limits = {
    data: bytes(env, 'HIPPOTROPHY_MAX_DATA_BYTES', config.limits.data),
    envelope: bytes(env, 'HIPPOTROPHY_MAX_ENVELOPE_BYTES', config.limits.envelope),
    photo: bytes(env, 'HIPPOTROPHY_MAX_PHOTO_BYTES', config.limits.photo),
  }
  config.uploadsHeld = bytes(env, 'HIPPOTROPHY_MAX_HELD_BYTES', config.uploadsHeld)
  config.secureCookie = !on(env.HIPPOTROPHY_INSECURE_COOKIE)
  config.trustProxy = on(env.HIPPOTROPHY_TRUST_PROXY)
  const name = env.HIPPOTROPHY_USER
  const password = env.HIPPOTROPHY_PASSWORD
  return {
    config,
    host: env.HIPPOTROPHY_LISTEN_HOST || '127.0.0.1',
    port: bytes(env, 'HIPPOTROPHY_LISTEN_PORT', 8080),
    first: name && password ? { name, password } : undefined,
  }
}

function on(value: string | undefined): boolean {
  return value === '1' || value === 'true' || value === 'yes'
}

function bytes(env: NodeJS.ProcessEnv, name: string, otherwise: number): number {
  const value = env[name]
  if (value === undefined || value === '') return otherwise
  if (!/^[1-9]\d{0,11}$/.test(value)) throw new Error(`${name} has to be a whole number above 0, not "${value}".`)
  return Number(value)
}

/** What the web app's build says about itself, in web-app.json beside its page. */
async function webFormats(publicFolder: string): Promise<FormatRange | undefined> {
  const found = (await readJSON(join(publicFolder, 'web-app.json'))) as { syncFormat?: Partial<FormatRange> } | undefined
  const range = found?.syncFormat
  return typeof range?.min === 'number' && typeof range.max === 'number' ? { min: range.min, max: range.max } : undefined
}
