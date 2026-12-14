import { describe, expect, test } from 'vitest'
import { daysToDrop, utcDay } from '../src/store.ts'
import { bench, day, device, document, tag, write, type Bench, type Headers } from './helpers.ts'

interface Listed {
  day: string
  rev: number
  etag: string
  syncFormat: number
  updatedAt: string
  size: number
}

async function days(server: Bench, who: Headers): Promise<Listed[]> {
  const response = await fetch(`${server.url}/api/history`, { headers: who })
  expect(response.status).toBe(200)
  return ((await response.json()) as { days: Listed[] }).days
}

describe('the daily copies', () => {
  test('writes within a day leave no copy', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    await write(server, alex, one, null)
    server.later(3 * 60 * 60 * 1000)
    await write(server, alex, two, tag(1, one))
    server.later(3 * 60 * 60 * 1000)
    await write(server, alex, document('three'), tag(2, two))
    expect(await days(server, alex)).toEqual([])
  })

  test('the first write of a later day keeps the last state of the day before', async () => {
    const server = await bench()
    const alex = await device(server)
    const morning = document('in the morning')
    const evening = document('in the evening')
    const nextDay = document('the next day')
    await write(server, alex, morning, null)
    server.at('2026-03-02T21:30:00Z')
    await write(server, alex, evening, tag(1, morning))
    server.at('2026-03-03T06:00:00Z')
    await write(server, alex, nextDay, tag(2, evening))

    expect(await days(server, alex)).toEqual([
      { day: '2026-03-02', rev: 2, etag: tag(2, evening).slice(1, -1), syncFormat: 3, updatedAt: '2026-03-02T21:30:00.000Z', size: evening.length },
    ])
    const kept = await fetch(`${server.url}/api/history/2026-03-02`, { headers: alex })
    expect(kept.status).toBe(200)
    expect(kept.headers.get('content-type')).toBe('application/gzip')
    expect(kept.headers.get('etag')).toBe(tag(2, evening))
    expect(kept.headers.get('x-sync-format')).toBe('3')
    expect(Buffer.from(await kept.arrayBuffer()).equals(evening)).toBe(true)
  })

  test('a later write on the same day leaves the copy as it is', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    await write(server, alex, one, null)
    server.later(day)
    await write(server, alex, two, tag(1, one))
    server.later(60 * 60 * 1000)
    await write(server, alex, document('three'), tag(2, two))
    expect((await days(server, alex)).map((kept) => [kept.day, kept.rev])).toEqual([['2026-03-02', 1]])
  })

  test('days without a write are not days', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    await write(server, alex, one, null)
    server.later(5 * day)
    await write(server, alex, document('two'), tag(1, one))
    // One copy, under the day the state is from, not under the days it stood there.
    expect((await days(server, alex)).map((kept) => kept.day)).toEqual(['2026-03-02'])
  })

  test('the day is the UTC day, whatever the clock on the wall says', async () => {
    const server = await bench()
    const alex = await device(server)
    const one = document('one')
    const two = document('two')
    server.at('2026-03-02T23:30:00Z')
    await write(server, alex, one, null)
    server.at('2026-03-02T23:59:59Z')
    await write(server, alex, two, tag(1, one))
    expect(await days(server, alex)).toEqual([])
    server.at('2026-03-03T00:00:01Z')
    await write(server, alex, document('three'), tag(2, two))
    expect((await days(server, alex)).map((kept) => [kept.day, kept.rev])).toEqual([['2026-03-02', 2]])
  })

  test('the newest 14 days with changes are kept, newest first', async () => {
    const server = await bench()
    const alex = await device(server)
    let on: string | null = null
    for (let index = 0; index < 17; index += 1) {
      const response = await write(server, alex, document(`day ${index}`), on)
      on = response.headers.get('etag')
      // Every second day, so that the count is of days with changes.
      server.later(2 * day)
    }
    const kept = await days(server, alex)
    expect(kept).toHaveLength(14)
    // 17 writes on 2 March and every second day after: the last is current, the 16 before were days, the oldest 2 are gone.
    expect(kept[0]?.day).toBe('2026-04-01')
    expect(kept.at(-1)?.day).toBe('2026-03-06')
    expect(kept.map((entry) => entry.rev)).toEqual([16, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3])
    expect((await fetch(`${server.url}/api/history/2026-03-04`, { headers: alex })).status).toBe(404)
    expect((await fetch(`${server.url}/api/history/2026-03-06`, { headers: alex })).status).toBe(200)
  })

  test('a day that was not kept, or is no day, is not there', async () => {
    const server = await bench()
    const alex = await device(server)
    for (const name of ['2026-03-02', 'yesterday', '2026-3-2', '2026-03-02.json.gz']) {
      const response = await fetch(`${server.url}/api/history/${name}`, { headers: alex })
      expect(response.status).toBe(404)
    }
  })

  test('the days of one account are not the days of another', async () => {
    const server = await bench()
    const alex = await device(server, 'alex')
    const sam = await device(server, 'sam')
    const one = document('one')
    await write(server, alex, one, null)
    server.later(day)
    await write(server, alex, document('two'), tag(1, one))
    expect(await days(server, alex)).toHaveLength(1)
    expect(await days(server, sam)).toEqual([])
    expect((await fetch(`${server.url}/api/history/2026-03-02`, { headers: sam })).status).toBe(404)
  })
})

describe('which days go', () => {
  test('none while there are no more than are kept', () => {
    expect(daysToDrop([], 14)).toEqual([])
    expect(daysToDrop(['2026-03-02', '2026-03-01'], 2)).toEqual([])
  })

  test('the oldest beyond those kept, in whatever order they are listed', () => {
    expect(daysToDrop(['2026-03-03', '2026-03-01', '2026-03-04', '2026-03-02'], 2)).toEqual(['2026-03-01', '2026-03-02'])
    expect(daysToDrop(['2025-12-31', '2026-01-01'], 1)).toEqual(['2025-12-31'])
  })

  test('a day is read off UTC', () => {
    expect(utcDay('2026-03-02T23:59:59.999Z')).toBe('2026-03-02')
    expect(utcDay(new Date('2026-03-03T00:00:00+02:00'))).toBe('2026-03-02')
  })
})

describe('a clock that is set back', () => {
  test('does not write over a day that is kept', async () => {
    const server = await bench()
    const alex = await device(server)
    const monday = document('the last of monday')
    const tuesday = document('on tuesday')
    const mondayAgain = document('with the clock back on monday')
    const tuesdayAgain = document('on tuesday, the clock right again')
    await write(server, alex, monday, null)
    server.at('2026-03-03T08:00:00Z')
    expect((await write(server, alex, tuesday, tag(1, monday))).status).toBe(200)
    server.at('2026-03-02T20:00:00Z')
    expect((await write(server, alex, mondayAgain, tag(2, tuesday))).status).toBe(200)
    server.at('2026-03-03T09:00:00Z')
    expect((await write(server, alex, tuesdayAgain, tag(3, mondayAgain))).status).toBe(200)

    expect((await days(server, alex)).map((kept) => [kept.day, kept.rev])).toEqual([['2026-03-02', 1]])
    const kept = await fetch(`${server.url}/api/history/2026-03-02`, { headers: alex })
    expect(Buffer.from(await kept.arrayBuffer()).equals(monday)).toBe(true)
  })
})
