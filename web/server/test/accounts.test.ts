import { readFile, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { describe, expect, test } from 'vitest'
import { Accounts, scryptCost } from '../src/accounts.ts'
import { run, type Terminal } from '../src/commands.ts'
import { defaults } from '../src/config.ts'
import { start } from '../src/service.ts'
import { afterwards, bench, device, folder, passwordOf, quick, signIn, type Bench } from './helpers.ts'

/** A terminal that types the given passwords, one for each time it is asked. */
function typing(passwords: string[], interactive = false): Terminal & { said: string[]; asked: string[] } {
  const said: string[] = []
  const asked: string[] = []
  return {
    said,
    asked,
    interactive,
    password: async (prompt) => {
      asked.push(prompt)
      return passwords.shift() ?? ''
    },
    say: (line) => void said.push(line),
  }
}

/** The command, beside a running server: its own look at the same folder. */
function command(server: Bench, args: string[], terminal: Terminal): Promise<number> {
  return run(args, new Accounts(server.folder, quick, server.config.now), terminal)
}

describe('the hippotrophy command', () => {
  test('makes a user who can sign in at once, with the server running', async () => {
    const server = await bench()
    const terminal = typing(['a password typed in'])
    expect(await command(server, ['user', 'add', 'alex'], terminal)).toBe(0)
    expect(terminal.said).toEqual(['Made the user alex.'])
    expect((await signIn(server, { user: 'alex', password: 'a password typed in' })).status).toBe(200)
  })

  test('asks a person twice and takes nothing when the two differ', async () => {
    const server = await bench()
    const same = typing(['typed carefully', 'typed carefully'], true)
    expect(await command(server, ['user', 'add', 'alex'], same)).toBe(0)
    expect(same.asked).toEqual(['Password: ', 'Once more: '])

    const different = typing(['typed carefully', 'typed carelessly'], true)
    expect(await command(server, ['user', 'add', 'sam'], different)).toBe(1)
    expect(different.said).toEqual(['The two are not the same. Nothing was changed.'])
    expect(await server.app.accounts.named('sam')).toBeUndefined()
  })

  test('does not make a user twice, whatever the capitals, and says so before asking for a password', async () => {
    const server = await bench()
    await command(server, ['user', 'add', 'alex'], typing(['the first']))
    const again = typing(['the second'])
    expect(await command(server, ['user', 'add', 'Alex'], again)).toBe(1)
    expect(again.said).toEqual(['There is a user Alex already.'])
    expect(again.asked).toEqual([])
    expect((await signIn(server, { user: 'alex', password: 'the first' })).status).toBe(200)
    expect(await server.app.accounts.all()).toHaveLength(1)
  })

  test('takes no name that is none and no empty password', async () => {
    const server = await bench()
    for (const name of ['.alex', 'alex smith', 'a/b', 'ä', 'x'.repeat(65)]) {
      expect([name, await command(server, ['user', 'add', name], typing(['a password']))]).toEqual([name, 1])
    }
    const empty = typing([''])
    expect(await command(server, ['user', 'add', 'alex'], empty)).toBe(1)
    expect(empty.said).toEqual(['A password has 1 to 1024 characters.'])
    expect(await server.app.accounts.all()).toEqual([])
  })

  test('gives a user a new password, which signs out its devices', async () => {
    const server = await bench()
    const phone = await device(server)
    const terminal = typing(['a new one'])
    expect(await command(server, ['user', 'password', 'alex'], terminal)).toBe(0)
    expect(terminal.said).toEqual(['alex has a new password. Its devices and browsers are signed out.'])
    expect((await fetch(`${server.url}/api/session`, { headers: phone })).status).toBe(401)
    expect((await signIn(server, { user: 'alex', password: passwordOf('alex') })).status).toBe(401)
    expect((await signIn(server, { user: 'alex', password: 'a new one' })).status).toBe(200)
  })

  test('has no password for a user there is not', async () => {
    const server = await bench()
    const terminal = typing(['a new one'])
    expect(await command(server, ['user', 'password', 'sam'], terminal)).toBe(1)
    expect(terminal.said).toEqual(['There is no user sam.'])
    expect(terminal.asked).toEqual([])
  })

  test('lists the users', async () => {
    const server = await bench()
    const none = typing([])
    expect(await command(server, ['user', 'list'], none)).toBe(0)
    expect(none.said).toEqual(['There is no user yet.'])
    await command(server, ['user', 'add', 'alex'], typing(['one']))
    await command(server, ['user', 'add', 'sam'], typing(['two']))
    const both = typing([])
    await command(server, ['user', 'list'], both)
    expect(both.said).toEqual(['alex', 'sam'])
  })

  test('says how it is used when it is not used that way', async () => {
    const server = await bench()
    for (const args of [[], ['user'], ['user', 'add'], ['user', 'add', 'alex', 'sam'], ['user', 'remove', 'alex'], ['users']]) {
      const terminal = typing(['a password'])
      expect(await command(server, args, terminal)).toBe(2)
      expect(terminal.said.join('\n')).toContain('hippotrophy user add <name>')
    }
    expect(await server.app.accounts.all()).toEqual([])
  })
})

describe('accounts', () => {
  test('a password is the same password however its letters are put together', async () => {
    const accounts = new Accounts(await folder(), quick, () => new Date())
    // ü as one character, and as u with the dots added: an iPhone and a Mac do not agree on which they send.
    await accounts.add('alex', 'müde')
    expect((await accounts.verify('alex', 'müde'))?.name).toBe('alex')
    expect(await accounts.verify('alex', 'mude')).toBeUndefined()
  })

  test('each account has an id of its own that a new password does not change', async () => {
    const accounts = new Accounts(await folder(), quick, () => new Date('2026-03-02T10:00:00Z'))
    const alex = await accounts.add('alex', 'one')
    const sam = await accounts.add('sam', 'one')
    expect(alex.id).not.toBe(sam.id)
    // The same password, salted apart.
    expect(alex.password.hash).not.toBe(sam.password.hash)
    const changed = await accounts.setPassword('alex', 'two')
    expect(changed.id).toBe(alex.id)
    expect(changed.credentials).toBe(2)
    expect(changed.createdAt).toBe('2026-03-02T10:00:00.000Z')
  })

  test('what a password costs to try is kept with it, so an older hash still checks after the cost rose', async () => {
    const path = await folder()
    await new Accounts(path, quick, () => new Date()).add('alex', 'from before')
    const dearer = new Accounts(path, { N: 2 ** 11, r: 8, p: 1 }, () => new Date())
    expect((await dearer.verify('alex', 'from before'))?.name).toBe('alex')
    const sam = await dearer.add('sam', 'from now')
    expect(sam.password.N).toBe(2 ** 11)
  })

  test('the cost in use is one a password is worth', () => {
    // 32 MiB and three passes for each try; the tests use less so that they finish.
    expect(scryptCost).toEqual({ N: 32768, r: 8, p: 3 })
    expect(defaults('.').scrypt).toBe(scryptCost)
  })

  test('a file from a newer server is not read as if it were this one', async () => {
    const path = await folder()
    await writeFile(join(path, 'accounts.json'), JSON.stringify({ version: 2, users: {} }))
    await expect(new Accounts(path, quick, () => new Date()).all()).rejects.toThrow('written by a newer HippoTrophy server')
  })

  test('a file that is not JSON is an error, not an empty list to add a first user to', async () => {
    const path = await folder()
    await writeFile(join(path, 'accounts.json'), '{"version":1,"accounts":[')
    await expect(new Accounts(path, quick, () => new Date()).all()).rejects.toThrow('is not JSON')
  })
})

describe('the first user', () => {
  function settings(path: string, first: { name: string; password: string } | undefined, lines: string[] = []) {
    const config = { ...defaults(path), scrypt: quick, log: (line: string) => void lines.push(line) }
    return { config, host: '127.0.0.1', port: 0, first }
  }

  async function login(port: number, user: string, password: string): Promise<number> {
    const response = await fetch(`http://127.0.0.1:${port}/api/session`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ user, password }),
    })
    return response.status
  }

  test('is made from the environment when there is none', async () => {
    const path = await folder()
    const lines: string[] = []
    const server = await start(settings(path, { name: 'alex', password: 'from the environment' }, lines))
    afterwards(() => server.close())
    expect(lines).toContain('Made the first user, alex.')
    expect(await login(server.port, 'alex', 'from the environment')).toBe(200)
    expect(await readFile(join(path, 'accounts.json'), 'utf8')).not.toContain('from the environment')
  })

  test('stays as it is once it is there: the environment neither changes its password nor adds a second', async () => {
    const path = await folder()
    const first = await start(settings(path, { name: 'alex', password: 'from the environment' }))
    await first.close()
    const lines: string[] = []
    const second = await start(settings(path, { name: 'sam', password: 'another' }, lines))
    afterwards(() => second.close())
    expect(lines.some((line) => line.startsWith('Made the first user'))).toBe(false)
    expect(await login(second.port, 'alex', 'from the environment')).toBe(200)
    expect(await login(second.port, 'sam', 'another')).toBe(401)
  })

  test('is asked for when there is none and the environment names none', async () => {
    const path = await folder()
    const lines: string[] = []
    const server = await start(settings(path, undefined, lines))
    afterwards(() => server.close())
    expect(lines).toContain('There is no user yet. Make one with: hippotrophy user add <name>')
  })

  test('with a name that is none, the server does not start and gives the folder back', async () => {
    const path = await folder()
    await expect(start(settings(path, { name: 'alex smith', password: 'x' }))).rejects.toThrow('A user name holds')
    const server = await start(settings(path, { name: 'alex', password: 'x' }))
    afterwards(() => server.close())
    expect(await login(server.port, 'alex', 'x')).toBe(200)
  })
})
