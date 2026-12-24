import type { HeartRateRecord } from './backup'
import type { LoggedSet } from './document'

/**
 * A set timed with the clock whose duration was corrected: the average of
 * its heart rate is over another time now. As the app works it out
 * (`TimedSet.measure` in `SharedWithWatch/SetTiming.swift`). A heart rate
 * typed in stays, and so does one whose measurement is not here.
 */
export function measured(set: LoggedSet, heartRate: HeartRateRecord | undefined): LoggedSet {
  const { timing } = set
  const value = set.values.find((v) => v.type === 'heartRate')
  if (!set.done || !timing || !value || !heartRate) return set
  if (whole(value.number) !== timing.heartRate) return set
  const trained = whole(set.values.find((v) => v.type === 'time')?.number) ?? timing.seconds
  const average = averageOver(stretches(timing, trained), heartRate)
  if (average === 'nothing') return set
  const beats = average === 'tooLittle' ? {} : { heartRate: average }
  const { heartRate: _, ...clock } = timing
  const { number: __, ...field } = value
  return {
    ...set,
    timing: { ...clock, ...beats },
    values: set.values.map((v) => (v !== value ? v : average === 'tooLittle' ? field : { ...field, number: average })),
  }
}

function whole(number: number | undefined): number | undefined {
  return number === undefined ? undefined : Math.trunc(number)
}

/** From one moment to another, in seconds. */
type Stretch = [from: number, to: number]

const seconds = (moment: string) => new Date(moment).getTime() / 1000

/** The first `trained` seconds as they lay in the day, one stretch between each two pauses. */
function stretches({ startedAt, pauses }: NonNullable<LoggedSet['timing']>, trained: number): Stretch[] {
  let left = trained
  let from = seconds(startedAt)
  const result: Stretch[] = []
  for (const pause of pauses.map((p): Stretch => [seconds(p.from), seconds(p.to)]).sort((a, b) => a[0] - b[0])) {
    if (left <= 0) break
    const length = Math.min(left, pause[0] - from)
    if (length > 0) result.push([from, from + length])
    left -= Math.max(0, length)
    from = Math.max(from, pause[1])
  }
  if (left > 0) result.push([from, from + left])
  return result
}

/** The average over them from the thinned values; `tooLittle` when less than half of the time was measured. */
function averageOver(stretches: Stretch[], { parts }: HeartRateRecord): number | 'nothing' | 'tooLittle' {
  const length = stretches.reduce((sum, [from, to]) => sum + to - from, 0)
  if (length <= 0) return 'nothing'
  let covered = 0
  let sum = 0
  for (const part of parts) {
    const start = seconds(part.startedAt)
    part.values.forEach((value, index) => {
      const at = start + index * part.secondsPerValue
      for (const [from, to] of stretches) {
        const overlap = Math.min(to, at + part.secondsPerValue) - Math.max(from, at)
        if (overlap <= 0) continue
        covered += overlap
        sum += overlap * value
      }
    })
  }
  if (covered <= 0) return 'nothing'
  return covered * 2 < length ? 'tooLittle' : Math.round(sum / covered)
}
