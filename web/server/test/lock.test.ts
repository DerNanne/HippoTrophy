import { readdir, readFile, writeFile } from 'node:fs/promises'
import { connect } from 'node:net'
import { join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'
import { describe, expect, test } from 'vitest'
import { defaults } from '../src/config.ts'
import { FolderInUse, FolderLock, type LockTimes } from '../src/lock.ts'
import { start } from '../src/service.ts'
import { afterwards, folder, quick } from './helpers.ts'

/**
 * The real ones are 10 s, 30 s and 1 s. Quick enough to wait for, and with
 * twelve beats in the time a mark is watched, so that a slow machine does
 * not make a running server look gone.
 */
const times: LockTimes = { beat: 50, stale: 600, poll: 25 }

/** Writes another server's mark until the one holding the folder has seen it: its own next beat may write over the first. */
async function takenOverUntil(path: string, seen: () => boolean): Promise<string> {
  const other = JSON.stringify({ id: 'the one that took over', beat: 0 })
  for (let tries = 0; tries < 40 && !seen(); tries += 1) {
    await writeFile(join(path, '.lock'), other)
    await sleep(times.beat)
  }
  return other
}

async function take(path: string, onLost: () => void = () => undefined, onWaiting?: () => void): Promise<FolderLock> {
  const lock = await FolderLock.take(path, { onLost, onWaiting }, times)
  afterwards(() => lock.release())
  return lock
}

async function exists(path: string): Promise<boolean> {
  return readFile(path).then(
    () => true,
    () => false,
  )
}

describe('one server for one folder', () => {
  test('the first one gets the folder at once and leaves its mark', async () => {
    const path = await folder()
    const began = performance.now()
    await take(path)
    expect(performance.now() - began).toBeLessThan(times.stale)
    expect(JSON.parse(await readFile(join(path, '.lock'), 'utf8'))).toMatchObject({ beat: 0 })
  })

  test('the mark of a running server keeps changing', async () => {
    const path = await folder()
    await take(path)
    const first = await readFile(join(path, '.lock'), 'utf8')
    await sleep(times.beat * 3)
    const later = await readFile(join(path, '.lock'), 'utf8')
    expect(later).not.toBe(first)
    expect((JSON.parse(later) as { id: string }).id).toBe((JSON.parse(first) as { id: string }).id)
  })

  test('a second one is turned away while the first is running, and the first goes on', async () => {
    const path = await folder()
    let lost = false
    await take(path, () => {
      lost = true
    })
    let waited = false
    await expect(
      take(
        path,
        () => undefined,
        () => {
          waited = true
        },
      ),
    ).rejects.toBeInstanceOf(FolderInUse)
    expect(waited).toBe(true)
    await sleep(times.beat * 3)
    expect(lost).toBe(false)
  })

  test('once the first has stopped in good order, the next one starts at once', async () => {
    const path = await folder()
    const first = await take(path)
    await first.release()
    expect(await exists(join(path, '.lock'))).toBe(false)
    const began = performance.now()
    await take(path)
    expect(performance.now() - began).toBeLessThan(times.stale)
  })

  test('a mark left by a crash is taken over, but only after it was watched', async () => {
    const path = await folder()
    await writeFile(join(path, '.lock'), JSON.stringify({ id: 'a server that is no more', beat: 17 }))
    const began = performance.now()
    await take(path)
    expect(performance.now() - began).toBeGreaterThanOrEqual(times.stale)
    expect((JSON.parse(await readFile(join(path, '.lock'), 'utf8')) as { id: string }).id).not.toBe('a server that is no more')
  })

  test('a mark that is no mark at all is taken over the same way', async () => {
    const path = await folder()
    await writeFile(join(path, '.lock'), '')
    await take(path)
    expect(JSON.parse(await readFile(join(path, '.lock'), 'utf8'))).toMatchObject({ beat: 0 })
  })

  test('of two that take over the same stale mark, one has the folder', async () => {
    const path = await folder()
    await writeFile(join(path, '.lock'), JSON.stringify({ id: 'a server that is no more', beat: 17 }))
    const outcomes = await Promise.allSettled([take(path), take(path)])
    expect(outcomes.map((outcome) => outcome.status).sort()).toEqual(['fulfilled', 'rejected'])
    const refused = outcomes.find((outcome) => outcome.status === 'rejected')
    expect(refused?.status === 'rejected' && refused.reason).toBeInstanceOf(FolderInUse)
  })

  test('a stale mark that another one took over while the new mark was being written is left to them', async () => {
    const path = await folder()
    await writeFile(join(path, '.lock'), JSON.stringify({ id: 'left by a crash', beat: 7 }))
    const theirs = JSON.stringify({ id: 'the one that was quicker', beat: 0 })
    const taking = FolderLock.take(
      path,
      {
        onLost: () => undefined,
        // The new mark lies ready beside the stale one. Just then, the other one moves theirs over it.
        beforeTakeover: () => writeFile(join(path, '.lock'), theirs),
      },
      times,
    )
    await expect(taking).rejects.toBeInstanceOf(FolderInUse)
    expect(await readFile(join(path, '.lock'), 'utf8')).toBe(theirs)
    // And nothing of the one that gave way is left lying beside it.
    expect(await readdir(path)).toEqual(['.lock'])
  })

  test('a server whose mark another one wrote over is told, and leaves the other mark alone', async () => {
    const path = await folder()
    let lost = false
    const lock = await take(path, () => {
      lost = true
    })
    const other = await takenOverUntil(path, () => lost)
    expect(lost).toBe(true)
    await lock.release()
    expect(await readFile(join(path, '.lock'), 'utf8')).toBe(other)
  })

  test('a server that stops before it has noticed leaves the other mark alone too', async () => {
    const path = await folder()
    // Beats so far apart that none comes before the stop.
    const lock = await FolderLock.take(path, { onLost: () => undefined }, { ...times, beat: 60_000 })
    const other = JSON.stringify({ id: 'the one that took over', beat: 0 })
    await writeFile(join(path, '.lock'), other)
    await lock.release()
    expect(await readFile(join(path, '.lock'), 'utf8')).toBe(other)
  })
})

describe('the server and its folder', () => {
  function settings(path: string, lines: string[] = []) {
    const config = { ...defaults(path), scrypt: quick, log: (line: string) => void lines.push(line) }
    return { config, host: '127.0.0.1', port: 0, first: undefined }
  }

  test('a second server on the folder does not start', async () => {
    const path = await folder()
    const lines: string[] = []
    const first = await start(settings(path), { lockTimes: times })
    afterwards(() => first.close())
    await expect(start(settings(path, lines), { lockTimes: times })).rejects.toBeInstanceOf(FolderInUse)
    expect(lines.some((line) => line.includes('marked as in use'))).toBe(true)
    // The first one still answers.
    expect((await fetch(`http://127.0.0.1:${first.port}/api/version`)).status).toBe(200)
  })

  test('a stopped server gives the folder back and no longer answers', async () => {
    const path = await folder()
    const first = await start(settings(path), { lockTimes: times })
    await first.close()
    expect(await exists(join(path, '.lock'))).toBe(false)
    await expect(fetch(`http://127.0.0.1:${first.port}/api/version`)).rejects.toThrow()
    const second = await start(settings(path), { lockTimes: times })
    afterwards(() => second.close())
    expect((await fetch(`http://127.0.0.1:${second.port}/api/version`)).status).toBe(200)
  })

  test('asked to stop a second time while it is stopping, it still lets go of the folder first', async () => {
    const path = await folder()
    const server = await start(settings(path), { lockTimes: times })
    void server.close()
    // As a second signal would: whoever waits for this one leaves right after.
    await server.close()
    expect(await exists(join(path, '.lock'))).toBe(false)
  })

  test('a connection on which nothing moves is closed after a while', async () => {
    const path = await folder()
    const server = await start(settings(path), { lockTimes: times, patience: { silence: 150, request: 60_000 } })
    afterwards(() => server.close())
    const socket = connect(server.port, '127.0.0.1')
    const began = performance.now()
    await new Promise<void>((resolve, reject) => {
      socket.once('close', () => resolve())
      socket.once('error', reject)
      // A request that begins and never goes on.
      socket.write('GET /api/version HTTP/1.1\r\nHost: 127.0.0.1\r\n')
    })
    expect(performance.now() - began).toBeLessThan(5000)
    // The server itself goes on answering.
    expect((await fetch(`http://127.0.0.1:${server.port}/api/version`)).status).toBe(200)
  })

  test('a server that lost the folder stops answering', async () => {
    const path = await folder()
    let told = false
    const first = await start(settings(path), {
      lockTimes: times,
      onLost: () => {
        told = true
      },
    })
    afterwards(() => first.close())
    await takenOverUntil(path, () => told)
    expect(told).toBe(true)
    await expect(fetch(`http://127.0.0.1:${first.port}/api/version`)).rejects.toThrow()
  })
})
