import { mkdir, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { describe, expect, test } from 'vitest'
import { defaults, fromEnvironment } from '../src/config.ts'
import { bench, device, folder, raw } from './helpers.ts'

/** A folder as the web app's build leaves one, with a file beside it that is nobody's to read. */
async function built(): Promise<string> {
  const around = await folder()
  await writeFile(join(around, 'beside.txt'), 'kept beside the web app')
  const path = join(around, 'site')
  await mkdir(join(path, 'assets'), { recursive: true })
  await writeFile(join(path, 'index.html'), '<!doctype html><title>HippoTrophy</title>')
  await writeFile(join(path, 'assets', 'index-3f9a1c.js'), 'console.log("the page")')
  await writeFile(join(path, 'assets', 'body.svg'), '<svg xmlns="http://www.w3.org/2000/svg"/>')
  await writeFile(join(path, 'web-app.json'), JSON.stringify({ syncFormat: { min: 3, max: 4 } }))
  await writeFile(join(path, '.hidden'), 'not for anyone')
  return path
}

describe('the web app', () => {
  test('is there for everyone: the page signs in, it is not signed in to', async () => {
    const server = await bench({ publicFolder: await built() })
    const response = await fetch(`${server.url}/`)
    expect(response.status).toBe(200)
    expect(response.headers.get('content-type')).toBe('text/html; charset=utf-8')
    expect(response.headers.get('cache-control')).toBe('no-cache')
    expect(response.headers.get('x-content-type-options')).toBe('nosniff')
    expect(await response.text()).toContain('<title>HippoTrophy</title>')
    expect(await (await fetch(`${server.url}/index.html`)).text()).toContain('<title>HippoTrophy</title>')
  })

  test('what the build named after its contents is kept by the browser', async () => {
    const server = await bench({ publicFolder: await built() })
    const script = await fetch(`${server.url}/assets/index-3f9a1c.js`)
    expect(script.status).toBe(200)
    expect(script.headers.get('content-type')).toBe('text/javascript; charset=utf-8')
    expect(script.headers.get('cache-control')).toBe('public, max-age=31536000, immutable')
    expect((await fetch(`${server.url}/assets/body.svg`)).headers.get('content-type')).toBe('image/svg+xml')
  })

  test('a page the browser has is not sent again', async () => {
    const server = await bench({ publicFolder: await built() })
    const first = await fetch(`${server.url}/`)
    const etag = first.headers.get('etag') ?? ''
    expect(etag).toMatch(/^"[0-9a-f]+-[0-9a-f]+"$/)
    const again = await fetch(`${server.url}/`, { headers: { 'If-None-Match': etag } })
    expect(again.status).toBe(304)
    expect((await again.arrayBuffer()).byteLength).toBe(0)
  })

  test('HEAD says how much there would be', async () => {
    const server = await bench({ publicFolder: await built() })
    const response = await fetch(`${server.url}/assets/index-3f9a1c.js`, { method: 'HEAD' })
    expect(response.status).toBe(200)
    expect(response.headers.get('content-length')).toBe('23')
  })

  test('what is not in the folder is not there, and neither is a folder or a hidden file', async () => {
    const server = await bench({ publicFolder: await built() })
    for (const path of ['/nothing.js', '/assets', '/assets/', '/.hidden', '/assets/../.hidden', '/index.html/']) {
      expect([path, (await raw(server, 'GET', path)).status]).toEqual([path, 404])
    }
  })

  test('no path leads out of the folder', async () => {
    const publicFolder = await built()
    const server = await bench({ publicFolder })
    const beside = join(publicFolder, '..', 'beside.txt')
    const ways = [
      '/../beside.txt',
      '/assets/../../beside.txt',
      '/%2e%2e/beside.txt',
      '/..%2fbeside.txt',
      '/assets/..%2f..%2fbeside.txt',
      '/assets/%2e%2e/%2e%2e/beside.txt',
      `/${encodeURIComponent(beside)}`,
      `/${beside}`,
    ]
    for (const path of ways) {
      const answer = await raw(server, 'GET', path)
      expect([path, answer.status]).toEqual([path, 404])
      expect(answer.body.toString()).not.toContain('kept beside')
    }
    expect((await raw(server, 'GET', '/%zz')).status).toBe(400)
  })

  test('the data is not in the folder, whatever the path', async () => {
    const server = await bench({ publicFolder: await built() })
    await device(server)
    for (const path of ['/accounts.json', '/../accounts.json', `/${encodeURIComponent(join(server.folder, 'accounts.json'))}`]) {
      const answer = await raw(server, 'GET', path)
      expect([path, answer.status]).toEqual([path, 404])
      expect(answer.body.toString()).not.toContain('alex')
    }
  })

  test('is only read', async () => {
    const server = await bench({ publicFolder: await built() })
    const response = await fetch(`${server.url}/index.html`, { method: 'POST', body: 'x' })
    expect(response.status).toBe(405)
    expect(response.headers.get('allow')).toBe('GET, HEAD')
  })

  test('without a built web app, the server answers under /api only', async () => {
    const server = await bench()
    expect((await fetch(`${server.url}/`)).status).toBe(404)
    expect((await fetch(`${server.url}/api/version`)).status).toBe(200)
  })
})

describe('/api', () => {
  test('says what runs here, to anyone', async () => {
    const server = await bench({ commit: '0a1b2c3', webFormats: { min: 3, max: 4 } })
    const response = await fetch(`${server.url}/api/version`)
    expect(response.status).toBe(200)
    expect(response.headers.get('cache-control')).toBe('no-store')
    expect(response.headers.get('date')).not.toBeNull()
    expect(await response.json()).toEqual({
      name: 'HippoTrophy',
      api: 1,
      version: defaults('.').version,
      commit: '0a1b2c3',
      syncFormat: { min: 3, max: 4 },
      limits: { data: 16 * 1024 * 1024, envelope: 1024 * 1024, photo: 10 * 1024 * 1024 },
      time: '2026-03-02T10:00:00.000Z',
    })
  })

  test('says so when it knows neither its commit nor a web app', async () => {
    const server = await bench()
    const body = (await (await fetch(`${server.url}/api/version`)).json()) as Record<string, unknown>
    expect(body.commit).toBeNull()
    expect(body.syncFormat).toBeNull()
    expect(body.version).toMatch(/^\d+\.\d+\.\d+$/)
  })

  test('has nothing where nothing is, and says which methods a place takes', async () => {
    const server = await bench()
    const alex = await device(server)
    for (const path of ['/api', '/api/', '/api/nothing', '/api/data/', '/api/data/1', '/api/session/alex', '/api/version/']) {
      const response = await fetch(`${server.url}${path}`, { headers: alex })
      expect([path, response.status]).toEqual([path, 404])
      expect(response.headers.get('cache-control')).toBe('no-store')
    }
    const wrong = await fetch(`${server.url}/api/data`, { method: 'DELETE', headers: alex })
    expect(wrong.status).toBe(405)
    expect(wrong.headers.get('allow')).toBe('GET, HEAD, PUT')
    expect((await fetch(`${server.url}/api/history`, { method: 'PUT', headers: alex, body: 'x' })).status).toBe(405)
    expect((await fetch(`${server.url}/api/version`, { method: 'POST', body: 'x' })).status).toBe(405)
  })

  test('answers nothing a cache may keep, the refusals included', async () => {
    const server = await bench()
    const alex = await device(server)
    const answers = await Promise.all([
      fetch(`${server.url}/api/data`, { headers: alex }),
      fetch(`${server.url}/api/photos`, { headers: alex }),
      fetch(`${server.url}/api/history`, { headers: alex }),
      fetch(`${server.url}/api/session`, { headers: alex }),
      fetch(`${server.url}/api/session`),
      fetch(`${server.url}/api/photos/${'0'.repeat(64)}`, { headers: alex }),
    ])
    for (const answer of answers) expect(answer.headers.get('cache-control')).toBe('no-store')
  })
})

describe('the settings from the environment', () => {
  test('without any, the server keeps to this machine and a folder beside it', async () => {
    const settings = await fromEnvironment({})
    expect(settings.host).toBe('127.0.0.1')
    expect(settings.port).toBe(8080)
    expect(settings.first).toBeUndefined()
    expect(settings.config).toMatchObject({
      dataFolder: './data',
      publicFolder: undefined,
      commit: undefined,
      webFormats: undefined,
      secureCookie: true,
      trustProxy: false,
      keepDays: 14,
    })
  })

  test('the port on the host is not the port listened on', async () => {
    const settings = await fromEnvironment({ HIPPOTROPHY_PORT: '3180', HIPPOTROPHY_BIND: '0.0.0.0' })
    expect(settings.port).toBe(8080)
    expect(settings.host).toBe('127.0.0.1')
  })

  test('the web app says which formats it reads', async () => {
    const publicFolder = await built()
    const settings = await fromEnvironment({ HIPPOTROPHY_PUBLIC: publicFolder })
    expect(settings.config.webFormats).toEqual({ min: 3, max: 4 })
    const empty = await folder()
    expect((await fromEnvironment({ HIPPOTROPHY_PUBLIC: empty })).config.webFormats).toBeUndefined()
  })

  test('everything that can be set is taken', async () => {
    const settings = await fromEnvironment({
      HIPPOTROPHY_DATA: '/somewhere/data',
      HIPPOTROPHY_COMMIT: '0a1b2c3',
      HIPPOTROPHY_LISTEN_HOST: '0.0.0.0',
      HIPPOTROPHY_LISTEN_PORT: '9000',
      HIPPOTROPHY_MAX_DATA_BYTES: '1000',
      HIPPOTROPHY_MAX_ENVELOPE_BYTES: '100',
      HIPPOTROPHY_MAX_PHOTO_BYTES: '500',
      HIPPOTROPHY_TRUST_PROXY: '1',
      HIPPOTROPHY_INSECURE_COOKIE: '1',
      HIPPOTROPHY_USER: 'alex',
      HIPPOTROPHY_PASSWORD: 'change-me',
    })
    expect(settings).toMatchObject({ host: '0.0.0.0', port: 9000, first: { name: 'alex', password: 'change-me' } })
    expect(settings.config).toMatchObject({
      dataFolder: '/somewhere/data',
      commit: '0a1b2c3',
      limits: { data: 1000, envelope: 100, photo: 500 },
      trustProxy: true,
      secureCookie: false,
    })
  })

  test('a limit that is no number stops the start instead of meaning no limit', async () => {
    await expect(fromEnvironment({ HIPPOTROPHY_MAX_DATA_BYTES: '16MB' })).rejects.toThrow('HIPPOTROPHY_MAX_DATA_BYTES')
    await expect(fromEnvironment({ HIPPOTROPHY_MAX_PHOTO_BYTES: '0' })).rejects.toThrow('HIPPOTROPHY_MAX_PHOTO_BYTES')
  })

  test('a name without a password, or a password without a name, makes no account', async () => {
    expect((await fromEnvironment({ HIPPOTROPHY_USER: 'alex' })).first).toBeUndefined()
    expect((await fromEnvironment({ HIPPOTROPHY_PASSWORD: 'change-me' })).first).toBeUndefined()
  })
})
