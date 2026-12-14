/**
 * One thing at a time for each key. Everything that writes inside an
 * account's folder runs here under the account's id, so that a write reads
 * what the one before it left, not what stood there when both began.
 */
export class Queues {
  private readonly tails = new Map<string, Promise<void>>()

  run<Result>(key: string, task: () => Promise<Result>): Promise<Result> {
    const before = this.tails.get(key) ?? Promise.resolve()
    const result = before.then(task)
    // The next in line waits for this one whether it worked or not.
    const tail = result.then(
      () => undefined,
      () => undefined,
    )
    this.tails.set(key, tail)
    void tail.then(() => {
      if (this.tails.get(key) === tail) this.tails.delete(key)
    })
    return result
  }
}
