/**
 * Holds back whoever keeps getting the login wrong: so many tries in a
 * while for each key — an address, a user name — and then none until the
 * oldest of them is that while ago. Kept in memory only; a restart forgets.
 *
 * A try is counted when it begins and taken back when it turns out right,
 * so that many at once cannot all slip through before the first has failed.
 */
export class Attempts {
  private readonly limit: number
  private readonly window: number
  private readonly tries = new Map<string, number[]>()

  /** More keys than this and some go: the names tried are whatever a stranger types. */
  static readonly mostKeys = 10_000

  constructor(limit: number, window: number) {
    this.limit = limit
    this.window = window
  }

  /** How long the keys have to wait, in milliseconds. 0: go ahead. */
  blockedFor(keys: string[], now: number): number {
    let wait = 0
    for (const key of keys) {
      const recent = this.recent(key, now)
      const oldest = recent[0]
      if (recent.length >= this.limit && oldest !== undefined) wait = Math.max(wait, oldest + this.window - now)
    }
    return wait
  }

  /** Counts a try that is about to be made. */
  begin(keys: string[], now: number): void {
    for (const key of keys) {
      const recent = this.recent(key, now)
      recent.push(now)
      this.tries.delete(key)
      this.tries.set(key, recent)
    }
    this.letGo(now)
  }

  /**
   * With too many keys, the ones longest untouched go — but never one that
   * is being held back. Whoever fills this with made-up names and addresses
   * must not free the name they were guessing at.
   */
  private letGo(now: number): void {
    if (this.tries.size <= Attempts.mostKeys) return
    for (const key of [...this.tries.keys()]) {
      if (this.tries.size <= Attempts.mostKeys) break
      if (this.recent(key, now).length < this.limit) this.tries.delete(key)
    }
  }

  /** Takes back the try counted at `now`: it was right. */
  forgive(keys: string[], now: number): void {
    for (const key of keys) {
      const recent = this.tries.get(key)
      const index = recent?.lastIndexOf(now) ?? -1
      if (recent && index >= 0) recent.splice(index, 1)
      if (recent?.length === 0) this.tries.delete(key)
    }
  }

  private recent(key: string, now: number): number[] {
    const recent = (this.tries.get(key) ?? []).filter((at) => at > now - this.window)
    if (recent.length > 0) this.tries.set(key, recent)
    else this.tries.delete(key)
    return recent
  }
}
