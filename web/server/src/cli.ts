import { createInterface } from 'node:readline'
import { Accounts } from './accounts.ts'
import { run, type Terminal } from './commands.ts'
import { defaults } from './config.ts'

// The `hippotrophy` command of the image. See commands.ts.

/** A password typed without being shown. */
function typed(prompt: string): Promise<string> {
  const input = process.stdin
  process.stderr.write(prompt)
  input.setRawMode(true)
  input.setEncoding('utf8')
  input.resume()
  return new Promise((resolve, reject) => {
    const characters: string[] = []
    const done = (): void => {
      input.off('data', onData)
      input.setRawMode(false)
      input.pause()
      process.stderr.write('\n')
    }
    const onData = (chunk: string): void => {
      for (const character of chunk) {
        if (character === '\r' || character === '\n') {
          done()
          resolve(characters.join(''))
          return
        }
        if (character === '\u0003' || character === '\u0004') {
          done()
          reject(new Error('Cancelled.'))
          return
        }
        if (character === '\u007f' || character === '\b') characters.pop()
        else characters.push(character)
      }
    }
    input.on('data', onData)
  })
}

/** The lines of a pipe, one for each time a password is asked for. */
function piped(): () => Promise<string> {
  const lines = createInterface({ input: process.stdin })[Symbol.asyncIterator]()
  return async () => {
    const next = await lines.next()
    return next.done ? '' : next.value
  }
}

const interactive = process.stdin.isTTY === true
const nextLine = interactive ? undefined : piped()
const terminal: Terminal = {
  interactive,
  password: (prompt) => (nextLine ? nextLine() : typed(prompt)),
  say: (line) => console.log(line),
}

const config = defaults(process.env.HIPPOTROPHY_DATA || './data')
try {
  process.exitCode = await run(process.argv.slice(2), new Accounts(config.dataFolder, config.scrypt, config.now), terminal)
} catch (error) {
  console.error(error instanceof Error ? error.message : error)
  process.exitCode = 1
}
process.stdin.destroy()
