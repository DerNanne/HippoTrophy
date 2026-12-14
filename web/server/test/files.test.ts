import { link, open, readdir, readFile, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { describe, expect, test } from 'vitest'
import { readJSON, writeWhole } from '../src/files.ts'
import { Queues } from '../src/queue.ts'
import { folder } from './helpers.ts'

describe('writing a file whole', () => {
  test('puts a new file in the place of the old one instead of writing into it', async () => {
    const path = join(await folder(), 'meta.json')
    await writeFile(path, 'the old one')
    // A second name for the old file, and a reader that has it open: both
    // keep the old file whole. Written into, they would see it change.
    await link(path, `${path}.before`)
    const reader = await open(path, 'r')
    try {
      await writeWhole(path, 'the new one')
      expect(await readFile(path, 'utf8')).toBe('the new one')
      expect(await readFile(`${path}.before`, 'utf8')).toBe('the old one')
      expect(await reader.readFile('utf8')).toBe('the old one')
    } finally {
      await reader.close()
    }
  })

  test('leaves nothing beside it', async () => {
    const path = await folder()
    await writeWhole(join(path, 'meta.json'), 'one')
    await writeWhole(join(path, 'meta.json'), 'two')
    expect(await readdir(path)).toEqual(['meta.json'])
  })

  test('writes over what a crash left beside it', async () => {
    const path = await folder()
    await writeFile(join(path, 'meta.json.tmp'), 'half of something much longer than what comes now')
    await writeWhole(join(path, 'meta.json'), 'whole')
    expect(await readFile(join(path, 'meta.json'), 'utf8')).toBe('whole')
    expect(await readdir(path)).toEqual(['meta.json'])
  })

  test('is for the server alone to read', async () => {
    const path = join(await folder(), 'accounts.json')
    await writeWhole(path, '{}')
    const handle = await open(path, 'r')
    try {
      expect((await handle.stat()).mode & 0o777).toBe(0o600)
    } finally {
      await handle.close()
    }
  })
})

describe('reading JSON', () => {
  test('no file is nothing; a file that is not JSON is an error', async () => {
    const path = await folder()
    expect(await readJSON(join(path, 'meta.json'))).toBeUndefined()
    await writeFile(join(path, 'meta.json'), '{"rev":')
    await expect(readJSON(join(path, 'meta.json'))).rejects.toThrow('is not JSON')
  })
})

describe('one at a time', () => {
  test('what is queued under one key runs in the order it came, each after the one before is done', async () => {
    const queues = new Queues()
    const order: string[] = []
    const task = (name: string, takes: number) => async () => {
      order.push(`${name} begins`)
      await new Promise((resolve) => setTimeout(resolve, takes))
      order.push(`${name} ends`)
      return name
    }
    const results = await Promise.all([queues.run('alex', task('first', 20)), queues.run('alex', task('second', 1)), queues.run('alex', task('third', 5))])
    expect(results).toEqual(['first', 'second', 'third'])
    expect(order).toEqual(['first begins', 'first ends', 'second begins', 'second ends', 'third begins', 'third ends'])
  })

  test('another key does not wait', async () => {
    const queues = new Queues()
    const order: string[] = []
    let release: () => void = () => undefined
    const held = queues.run('alex', async () => {
      await new Promise<void>((resolve) => {
        release = resolve
      })
      order.push('alex')
    })
    await queues.run('sam', async () => {
      order.push('sam')
    })
    release()
    await held
    expect(order).toEqual(['sam', 'alex'])
  })

  test('one that fails does not hold up the next, and fails for its own caller only', async () => {
    const queues = new Queues()
    const failed = queues.run('alex', async () => {
      throw new Error('this one')
    })
    const next = queues.run('alex', async () => 'the next')
    await expect(failed).rejects.toThrow('this one')
    expect(await next).toBe('the next')
  })
})
